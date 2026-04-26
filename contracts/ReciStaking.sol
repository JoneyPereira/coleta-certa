// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

/**
 * @title ReciStaking
 * @notice Contrato de staking de RECI com recompensa dinâmica baseada no
 *         preço ETH/USD via Chainlink (oráculo).
 *
 * Lógica de recompensa:
 *   APR base = 12% ao ano
 *   Bônus     = +1% para cada $100 de valorização do ETH acima de $2000
 *   Cap bônus = +8% (teto de 20% APR total)
 *
 * @dev Proteção contra reentrancy via ReentrancyGuard.
 *      Controle de acesso via AccessControl.
 */
contract ReciStaking is ReentrancyGuard, AccessControl {
    using SafeERC20 for IERC20;

    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    IERC20  public immutable reciToken;
    AggregatorV3Interface public immutable priceFeed; // ETH/USD Chainlink

    // ── Configurações de recompensa ──────────────────────────────────────────
    uint256 public constant BASE_APR_BPS    = 1200;  // 12.00%
    uint256 public constant MAX_BONUS_BPS   = 800;   // +8.00%
    uint256 public constant ETH_BONUS_BASE  = 2000e8; // $2000 (8 decimais Chainlink)
    uint256 public constant BONUS_PER_100   = 100;   // +1% a cada $100 acima do base
    uint256 public constant BPS_DENOMINATOR = 10_000;
    uint256 public constant SECONDS_PER_YEAR = 365 days;

    // ── Lock periods ─────────────────────────────────────────────────────────
    uint256 public constant LOCK_30  = 30 days;
    uint256 public constant LOCK_90  = 90 days;
    uint256 public constant LOCK_180 = 180 days;

    struct StakeInfo {
        uint256 amount;        // tokens em stake
        uint256 stakedAt;      // timestamp de entrada
        uint256 lockPeriod;    // duração do lock escolhida
        uint256 ethPriceAtStake; // preço ETH no momento do stake (para ref)
        bool    withdrawn;
    }

    mapping(address => StakeInfo[]) public stakes;

    uint256 public totalStaked;

    // ── Eventos ──────────────────────────────────────────────────────────────
    event Staked(address indexed user, uint256 amount, uint256 lockPeriod, uint256 ethPrice);
    event Unstaked(address indexed user, uint256 amount, uint256 reward);
    event EmergencyWithdraw(address indexed user, uint256 amount);

    constructor(address _reciToken, address _priceFeed, address admin) {
        reciToken  = IERC20(_reciToken);
        priceFeed  = AggregatorV3Interface(_priceFeed);
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, admin);
    }

    // ── Funções principais ───────────────────────────────────────────────────

    /**
     * @notice Faz stake de tokens RECI.
     * @param amount     Quantidade a ser stakada (wei)
     * @param lockPeriod Período de lock: 30, 90 ou 180 dias
     */
    function stake(uint256 amount, uint256 lockPeriod) external nonReentrant {
        require(amount > 0, "Staking: amount zero");
        require(
            lockPeriod == LOCK_30 || lockPeriod == LOCK_90 || lockPeriod == LOCK_180,
            "Staking: lock invalido"
        );

        uint256 currentPrice = _getEthPrice();

        reciToken.safeTransferFrom(msg.sender, address(this), amount);
        totalStaked += amount;

        stakes[msg.sender].push(StakeInfo({
            amount: amount,
            stakedAt: block.timestamp,
            lockPeriod: lockPeriod,
            ethPriceAtStake: currentPrice,
            withdrawn: false
        }));

        emit Staked(msg.sender, amount, lockPeriod, currentPrice);
    }

    /**
     * @notice Retira stake + recompensa após o lock expirar.
     * @param stakeIndex Índice do stake no array do usuário
     */
    function unstake(uint256 stakeIndex) external nonReentrant {
        StakeInfo storage s = stakes[msg.sender][stakeIndex];
        require(!s.withdrawn, "Staking: ja retirado");
        require(
            block.timestamp >= s.stakedAt + s.lockPeriod,
            "Staking: ainda em lock"
        );

        s.withdrawn = true;
        totalStaked -= s.amount;

        uint256 reward = calculateReward(msg.sender, stakeIndex);
        uint256 total  = s.amount + reward;

        reciToken.safeTransfer(msg.sender, total);
        emit Unstaked(msg.sender, s.amount, reward);
    }

    /**
     * @notice Saque emergencial sem recompensa (penalidade: sem reward).
     */
    function emergencyWithdraw(uint256 stakeIndex) external nonReentrant {
        StakeInfo storage s = stakes[msg.sender][stakeIndex];
        require(!s.withdrawn, "Staking: ja retirado");

        s.withdrawn = true;
        totalStaked -= s.amount;

        reciToken.safeTransfer(msg.sender, s.amount);
        emit EmergencyWithdraw(msg.sender, s.amount);
    }

    // ── Views ────────────────────────────────────────────────────────────────

    /**
     * @notice Calcula recompensa de um stake específico.
     *         Usa APR dinâmico baseado no preço atual do ETH.
     */
    function calculateReward(address user, uint256 stakeIndex)
        public
        view
        returns (uint256)
    {
        StakeInfo memory s = stakes[user][stakeIndex];
        if (s.withdrawn) return 0;

        uint256 elapsed   = block.timestamp - s.stakedAt;
        uint256 aprBps    = _currentAprBps();

        // Multiplicador por lock period
        uint256 lockMultiplier = _lockMultiplier(s.lockPeriod);

        uint256 reward = (s.amount * aprBps * lockMultiplier * elapsed)
            / (BPS_DENOMINATOR * 100 * SECONDS_PER_YEAR);

        return reward;
    }

    function getStakes(address user) external view returns (StakeInfo[] memory) {
        return stakes[user];
    }

    function currentAprBps() external view returns (uint256) {
        return _currentAprBps();
    }

    function getEthPrice() external view returns (uint256) {
        return _getEthPrice();
    }

    // ── Internos ─────────────────────────────────────────────────────────────

    function _getEthPrice() internal view returns (uint256) {
        (
            /* roundId */,
            int256 price,
            /* startedAt */,
            uint256 updatedAt,
            /* answeredInRound */
        ) = priceFeed.latestRoundData();
        require(price > 0, "Oracle: preco invalido");
        require(block.timestamp - updatedAt < 1 hours, "Oracle: dado desatualizado");
        return uint256(price);
    }

    function _currentAprBps() internal view returns (uint256) {
        uint256 ethPrice = _getEthPrice();
        uint256 bonusBps = 0;

        if (ethPrice > ETH_BONUS_BASE) {
            uint256 delta       = (ethPrice - ETH_BONUS_BASE) / 1e8; // em USD inteiro
            uint256 bonusSteps  = delta / BONUS_PER_100;
            bonusBps = bonusSteps * 100; // +1% (100 bps) por step
            if (bonusBps > MAX_BONUS_BPS) bonusBps = MAX_BONUS_BPS;
        }

        return BASE_APR_BPS + bonusBps;
    }

    /// @dev Multiplicador extra por lock: 30d=1x, 90d=1.25x, 180d=1.5x
    function _lockMultiplier(uint256 lockPeriod) internal pure returns (uint256) {
        if (lockPeriod == LOCK_180) return 150;
        if (lockPeriod == LOCK_90)  return 125;
        return 100;
    }

    // ── Admin ────────────────────────────────────────────────────────────────

    /// @notice Deposita tokens no contrato para pagar recompensas futuras
    function fundRewards(uint256 amount) external onlyRole(OPERATOR_ROLE) {
        reciToken.safeTransferFrom(msg.sender, address(this), amount);
    }
}

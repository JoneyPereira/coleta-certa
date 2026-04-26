// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

interface IReciToken {
    function mint(address to, uint256 amount, string calldata reason) external;
}

interface IRecyclerBadge {
    enum BadgeLevel { Iniciante, Ativo, Campeão, EcoHeroi }
    function mintBadge(
        address to,
        BadgeLevel level,
        uint256 deliveries,
        uint256 weightKg,
        string calldata tokenURI_
    ) external returns (uint256);
}

/**
 * @title RecyclingRegistry
 * @notice Contrato central do protocolo RecilaDAO.
 *         Registra entregas de recicláveis, emite RECI e aciona badge.
 *
 * Atores:
 *   - COLLECTOR_ROLE  : operador de ponto de coleta (cooperativa/prefeitura)
 *   - COOPERATIVE_ROLE: cooperativa verificada (pode registrar triagem)
 *   - DEFAULT_ADMIN   : prefeitura/DAO
 *
 * Fluxo:
 *   1. Morador chega no ponto com material
 *   2. Operador registra entrega → registerDelivery()
 *   3. Contrato calcula tokens (base * peso * fator material)
 *   4. Emite RECI para o morador
 *   5. Verifica se novo nível de badge foi atingido → emite NFT
 */
contract RecyclingRegistry is ReentrancyGuard, AccessControl {
    bytes32 public constant COLLECTOR_ROLE   = keccak256("COLLECTOR_ROLE");
    bytes32 public constant COOPERATIVE_ROLE = keccak256("COOPERATIVE_ROLE");

    IReciToken    public immutable reciToken;
    IRecyclerBadge public immutable badge;

    // ── Configuração de recompensa ───────────────────────────────────────────
    // Tokens base por kg de cada material (em RECI * 10^18)
    mapping(MaterialType => uint256) public rewardPerKg;

    enum MaterialType {
        PET,        // Plástico PET
        Aluminio,   // Alumínio/Latas
        Vidro,      // Vidro
        Papel,      // Papel/Papelão
        Eletronico, // E-lixo (maior incentivo)
        Organico    // Orgânico para compostagem
    }

    struct DeliveryRecord {
        address resident;
        MaterialType material;
        uint256 weightGrams;   // em gramas para precisão
        uint256 timestamp;
        string  collectionPoint;
        string  txHash;        // referência IPFS/off-chain
        bool    verifiedByCoop; // confirmado pela cooperativa
    }

    struct ResidentStats {
        uint256 totalDeliveries;
        uint256 totalWeightKg;
        uint256 totalTokensEarned;
        uint8   badgeLevel;  // 0-3
        bool    hasBadge;
    }

    // Pontos de coleta registrados
    mapping(string => bool) public collectionPoints;

    // deliveryId => record
    mapping(uint256 => DeliveryRecord) public deliveries;
    uint256 public deliveryCount;

    // resident => stats
    mapping(address => ResidentStats) public residentStats;

    // Eventos
    event DeliveryRegistered(
        uint256 indexed deliveryId,
        address indexed resident,
        MaterialType material,
        uint256 weightGrams,
        uint256 tokensAwarded,
        string  collectionPoint
    );
    event DeliveryVerified(uint256 indexed deliveryId, address cooperative);
    event BadgeUpgraded(address indexed resident, uint8 newLevel, uint256 tokenId);
    event CollectionPointAdded(string pointId);
    event RewardConfigured(MaterialType material, uint256 tokensPerKg);

    constructor(
        address _reciToken,
        address _badge,
        address admin
    ) {
        reciToken = IReciToken(_reciToken);
        badge     = IRecyclerBadge(_badge);
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(COLLECTOR_ROLE, admin);

        // Recompensas iniciais (tokens RECI por kg)
        rewardPerKg[MaterialType.PET]        = 10  * 10**18;
        rewardPerKg[MaterialType.Aluminio]   = 15  * 10**18;
        rewardPerKg[MaterialType.Vidro]      = 5   * 10**18;
        rewardPerKg[MaterialType.Papel]      = 3   * 10**18;
        rewardPerKg[MaterialType.Eletronico] = 50  * 10**18;
        rewardPerKg[MaterialType.Organico]   = 2   * 10**18;
    }

    // ── Funções principais ───────────────────────────────────────────────────

    /**
     * @notice Registra entrega de material reciclável.
     * @param resident       Endereço do morador
     * @param material       Tipo de material
     * @param weightGrams    Peso em gramas
     * @param collectionPoint ID do ponto de coleta
     * @param ipfsRef        Referência IPFS para evidências
     */
    function registerDelivery(
        address resident,
        MaterialType material,
        uint256 weightGrams,
        string calldata collectionPoint,
        string calldata ipfsRef
    ) external onlyRole(COLLECTOR_ROLE) nonReentrant returns (uint256) {
        require(resident != address(0), "Registry: residente invalido");
        require(weightGrams > 0,        "Registry: peso invalido");
        require(collectionPoints[collectionPoint], "Registry: ponto invalido");

        uint256 id = ++deliveryCount;

        deliveries[id] = DeliveryRecord({
            resident: resident,
            material: material,
            weightGrams: weightGrams,
            timestamp: block.timestamp,
            collectionPoint: collectionPoint,
            txHash: ipfsRef,
            verifiedByCoop: false
        });

        // Calcular recompensa proporcional ao peso
        uint256 weightKgScaled = weightGrams; // mantém gramas para precisão
        uint256 tokens = (rewardPerKg[material] * weightKgScaled) / 1000; // /1000 → gramas para kg

        // Atualizar stats do morador
        ResidentStats storage stats = residentStats[resident];
        stats.totalDeliveries++;
        stats.totalWeightKg   += weightGrams / 1000;
        stats.totalTokensEarned += tokens;

        // Emitir tokens
        reciToken.mint(resident, tokens, string(abi.encodePacked(
            "Entrega #", _uint2str(id), " - ", _materialName(material)
        )));

        // Verificar upgrade de badge
        _checkBadgeUpgrade(resident, stats);

        emit DeliveryRegistered(id, resident, material, weightGrams, tokens, collectionPoint);
        return id;
    }

    /**
     * @notice Cooperativa confirma e rastreia destino do material.
     */
    function verifyDelivery(uint256 deliveryId)
        external
        onlyRole(COOPERATIVE_ROLE)
    {
        DeliveryRecord storage d = deliveries[deliveryId];
        require(!d.verifiedByCoop, "Registry: ja verificado");
        d.verifiedByCoop = true;
        emit DeliveryVerified(deliveryId, msg.sender);
    }

    // ── Admin ────────────────────────────────────────────────────────────────

    function addCollectionPoint(string calldata pointId)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        collectionPoints[pointId] = true;
        emit CollectionPointAdded(pointId);
    }

    function setRewardPerKg(MaterialType material, uint256 tokensPerKg)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        rewardPerKg[material] = tokensPerKg;
        emit RewardConfigured(material, tokensPerKg);
    }

    function grantCooperativeRole(address coop) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _grantRole(COOPERATIVE_ROLE, coop);
    }

    // ── Internos ─────────────────────────────────────────────────────────────

    function _checkBadgeUpgrade(address resident, ResidentStats storage stats) internal {
        uint8 newLevel = stats.badgeLevel;

        if      (stats.totalDeliveries >= 200) newLevel = 3;
        else if (stats.totalDeliveries >= 50)  newLevel = 2;
        else if (stats.totalDeliveries >= 10)  newLevel = 1;
        else                                   newLevel = 0;

        if (newLevel > stats.badgeLevel || !stats.hasBadge) {
            stats.badgeLevel = newLevel;
            stats.hasBadge = true;

            uint256 tokenId = badge.mintBadge(
                resident,
                IRecyclerBadge.BadgeLevel(newLevel),
                stats.totalDeliveries,
                stats.totalWeightKg,
                "ipfs://QmRecilaDAO/badge-metadata"  // URI base IPFS
            );

            emit BadgeUpgraded(resident, newLevel, tokenId);
        }
    }

    function _materialName(MaterialType m) internal pure returns (string memory) {
        if (m == MaterialType.PET)        return "PET";
        if (m == MaterialType.Aluminio)   return "Aluminio";
        if (m == MaterialType.Vidro)      return "Vidro";
        if (m == MaterialType.Papel)      return "Papel";
        if (m == MaterialType.Eletronico) return "Eletronico";
        return "Organico";
    }

    function _uint2str(uint256 n) internal pure returns (string memory) {
        if (n == 0) return "0";
        uint256 j = n; uint256 len;
        while (j != 0) { len++; j /= 10; }
        bytes memory s = new bytes(len);
        while (n != 0) { len--; s[len] = bytes1(uint8(48 + n % 10)); n /= 10; }
        return string(s);
    }
}

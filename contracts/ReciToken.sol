// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Votes.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";

/**
 * @title ReciToken (RECI)
 * @notice Token de incentivo do protocolo RecilaDAO.
 *         Concedido a moradores ao entregar materiais recicláveis.
 *         Utilizado para governança (ERC20Votes) e staking.
 * @dev Integra ERC20Permit (gasless approvals) e ERC20Votes (DAO).
 */
contract ReciToken is ERC20, ERC20Burnable, ERC20Permit, ERC20Votes, AccessControl {
    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");

    /// @notice Supply máximo: 100 milhões de RECI
    uint256 public constant MAX_SUPPLY = 100_000_000 * 10 ** 18;

    event TokensMinted(address indexed to, uint256 amount, string reason);

    constructor(address admin) ERC20("ReciToken", "RECI") ERC20Permit("ReciToken") {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(MINTER_ROLE, admin);
    }

    /**
     * @notice Emite tokens para cidadão/cooperativa como recompensa.
     * @param to       Destinatário
     * @param amount   Quantidade em wei (18 decimais)
     * @param reason   Motivo legível (ex: "Entrega 5kg PET - Ponto A")
     */
    function mint(address to, uint256 amount, string calldata reason)
        external
        onlyRole(MINTER_ROLE)
    {
        require(totalSupply() + amount <= MAX_SUPPLY, "ReciToken: cap excedido");
        _mint(to, amount);
        emit TokensMinted(to, amount, reason);
    }

    // ── Overrides obrigatórios ERC20Votes ───────────────────────────────────

    function _update(address from, address to, uint256 value)
        internal
        override(ERC20, ERC20Votes)
    {
        super._update(from, to, value);
    }

    function nonces(address owner)
        public
        view
        override(ERC20Permit, Nonces)
        returns (uint256)
    {
        return super.nonces(owner);
    }
}

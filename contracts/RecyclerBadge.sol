// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import "@openzeppelin/contracts/token/ERC721/extensions/ERC721Enumerable.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/Counters.sol";

/**
 * @title RecyclerBadge (RBADGE)
 * @notice NFT ERC-721 concedido a cidadãos e cooperativas como certificado
 *         de participação no protocolo de reciclagem.
 *
 * Níveis de badge:
 *   0 = Iniciante  (primeira entrega)
 *   1 = Ativo      (≥ 10 entregas)
 *   2 = Campeão    (≥ 50 entregas)
 *   3 = Eco-Herói  (≥ 200 entregas ou cooperativa verificada)
 *
 * @dev Usa ERC721URIStorage para metadados on-chain/IPFS individuais.
 */
contract RecyclerBadge is ERC721, ERC721URIStorage, ERC721Enumerable, AccessControl {
    using Counters for Counters.Counter;

    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");

    Counters.Counter private _tokenIdCounter;

    enum BadgeLevel { Iniciante, Ativo, Campeão, EcoHeroi }

    struct BadgeData {
        BadgeLevel level;
        uint256 deliveries;   // total de entregas na época do mint
        uint256 weightKg;     // peso total reciclado (kg)
        uint256 mintedAt;
        address recipient;
    }

    mapping(uint256 => BadgeData) public badgeInfo;

    event BadgeMinted(
        address indexed to,
        uint256 indexed tokenId,
        BadgeLevel level,
        uint256 weightKg
    );

    constructor(address admin) ERC721("RecyclerBadge", "RBADGE") {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(MINTER_ROLE, admin);
    }

    /**
     * @notice Emite badge para um participante.
     * @param to          Destinatário
     * @param level       Nível do badge
     * @param deliveries  Contagem de entregas verificadas
     * @param weightKg    Peso total reciclado
     * @param tokenURI_   URI IPFS dos metadados JSON
     */
    function mintBadge(
        address to,
        BadgeLevel level,
        uint256 deliveries,
        uint256 weightKg,
        string calldata tokenURI_
    ) external onlyRole(MINTER_ROLE) returns (uint256) {
        uint256 tokenId = _tokenIdCounter.current();
        _tokenIdCounter.increment();

        _safeMint(to, tokenId);
        _setTokenURI(tokenId, tokenURI_);

        badgeInfo[tokenId] = BadgeData({
            level: level,
            deliveries: deliveries,
            weightKg: weightKg,
            mintedAt: block.timestamp,
            recipient: to
        });

        emit BadgeMinted(to, tokenId, level, weightKg);
        return tokenId;
    }

    // ── Views ────────────────────────────────────────────────────────────────

    function totalMinted() external view returns (uint256) {
        return _tokenIdCounter.current();
    }

    // ── Overrides obrigatórios ───────────────────────────────────────────────

    function _update(address to, uint256 tokenId, address auth)
        internal
        override(ERC721, ERC721Enumerable)
        returns (address)
    {
        return super._update(to, tokenId, auth);
    }

    function _increaseBalance(address account, uint128 value)
        internal
        override(ERC721, ERC721Enumerable)
    {
        super._increaseBalance(account, value);
    }

    function tokenURI(uint256 tokenId)
        public
        view
        override(ERC721, ERC721URIStorage)
        returns (string memory)
    {
        return super.tokenURI(tokenId);
    }

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721, ERC721URIStorage, ERC721Enumerable, AccessControl)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}

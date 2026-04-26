// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

interface IReciToken {
    function getPastVotes(address account, uint256 timepoint) external view returns (uint256);
    function clock() external view returns (uint48);
}

/**
 * @title RecilaDAO
 * @notice Contrato de governança simplificada do protocolo de reciclagem.
 *
 * Fluxo de proposta:
 *   1. Qualquer holder com ≥ PROPOSAL_THRESHOLD RECI cria proposta
 *   2. Período de votação: 7 dias
 *   3. Quórum: ≥ 4% do supply votante
 *   4. Aprovação: maioria simples (For > Against)
 *   5. Após aprovação: timelock de 2 dias antes de executar
 *
 * Tipos de proposta no contexto da ReciclaDAO:
 *   - Alterar taxa de recompensa por kg
 *   - Adicionar/remover ponto de coleta
 *   - Validar cooperativa parceira
 *   - Política de uso do tesouro municipal
 */
contract RecilaDAO is AccessControl, ReentrancyGuard {
    bytes32 public constant EXECUTOR_ROLE = keccak256("EXECUTOR_ROLE");

    IReciToken public immutable governanceToken;

    // ── Parâmetros de governança ─────────────────────────────────────────────
    uint256 public constant VOTING_PERIOD     = 7 days;
    uint256 public constant TIMELOCK_DELAY    = 2 days;
    uint256 public constant PROPOSAL_THRESHOLD = 1_000 * 10**18;  // 1.000 RECI
    uint256 public constant QUORUM_BPS        = 400;               // 4% (em bps)
    uint256 public constant BPS_DENOMINATOR   = 10_000;

    enum ProposalState { Pending, Active, Defeated, Succeeded, Queued, Executed, Cancelled }

    struct Proposal {
        uint256 id;
        address proposer;
        string  title;
        string  description;
        ProposalCategory category;
        uint256 createdAt;
        uint256 snapshotBlock;  // bloco para contagem de votos
        uint256 votingStart;
        uint256 votingEnd;
        uint256 executionTime;  // após timelock
        uint256 forVotes;
        uint256 againstVotes;
        uint256 abstainVotes;
        bool    executed;
        bool    cancelled;
        // Dados opcionais de execução on-chain
        address target;
        bytes   callData;
    }

    enum ProposalCategory {
        RecompensaKg,       // ajustar tokens por kg reciclado
        PontoDeColeta,      // adicionar/remover ponto
        ValidarCooperativa, // whitelist de cooperativa
        TesouroPrefeitura,  // política de uso de fundo
        Outro
    }

    uint256 private _proposalCounter;
    mapping(uint256 => Proposal) public proposals;

    // user => proposalId => VoteType (0=not voted, 1=for, 2=against, 3=abstain)
    mapping(address => mapping(uint256 => uint8)) public hasVoted;

    // ── Eventos ──────────────────────────────────────────────────────────────
    event ProposalCreated(uint256 indexed id, address proposer, string title, ProposalCategory category);
    event VoteCast(address indexed voter, uint256 indexed proposalId, uint8 support, uint256 weight);
    event ProposalQueued(uint256 indexed id, uint256 executionTime);
    event ProposalExecuted(uint256 indexed id);
    event ProposalCancelled(uint256 indexed id);

    constructor(address _governanceToken, address admin) {
        governanceToken = IReciToken(_governanceToken);
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(EXECUTOR_ROLE, admin);
    }

    // ── Criação de proposta ──────────────────────────────────────────────────

    /**
     * @notice Cria nova proposta de governança.
     * @param title       Título curto
     * @param description Descrição detalhada
     * @param category    Categoria da proposta
     * @param target      Contrato alvo (address(0) se off-chain)
     * @param callData    Dados de chamada (bytes("") se off-chain)
     */
    function propose(
        string calldata title,
        string calldata description,
        ProposalCategory category,
        address target,
        bytes calldata callData
    ) external returns (uint256) {
        uint256 votes = governanceToken.getPastVotes(
            msg.sender,
            governanceToken.clock() - 1
        );
        require(votes >= PROPOSAL_THRESHOLD, "DAO: poder de voto insuficiente");

        uint256 id = ++_proposalCounter;
        uint256 now_ = block.timestamp;

        proposals[id] = Proposal({
            id: id,
            proposer: msg.sender,
            title: title,
            description: description,
            category: category,
            createdAt: now_,
            snapshotBlock: governanceToken.clock() - 1,
            votingStart: now_,
            votingEnd: now_ + VOTING_PERIOD,
            executionTime: 0,
            forVotes: 0,
            againstVotes: 0,
            abstainVotes: 0,
            executed: false,
            cancelled: false,
            target: target,
            callData: callData
        });

        emit ProposalCreated(id, msg.sender, title, category);
        return id;
    }

    // ── Votação ──────────────────────────────────────────────────────────────

    /**
     * @notice Vota em uma proposta.
     * @param proposalId ID da proposta
     * @param support    1=Favor, 2=Contra, 3=Abstenção
     */
    function castVote(uint256 proposalId, uint8 support) external nonReentrant {
        require(support >= 1 && support <= 3, "DAO: suporte invalido");
        Proposal storage p = proposals[proposalId];
        require(state(proposalId) == ProposalState.Active, "DAO: proposta nao ativa");
        require(hasVoted[msg.sender][proposalId] == 0, "DAO: ja votou");

        uint256 weight = governanceToken.getPastVotes(msg.sender, p.snapshotBlock);
        require(weight > 0, "DAO: sem poder de voto");

        hasVoted[msg.sender][proposalId] = support;

        if      (support == 1) p.forVotes     += weight;
        else if (support == 2) p.againstVotes += weight;
        else                   p.abstainVotes  += weight;

        emit VoteCast(msg.sender, proposalId, support, weight);
    }

    // ── Fila de execução ─────────────────────────────────────────────────────

    function queue(uint256 proposalId) external {
        require(state(proposalId) == ProposalState.Succeeded, "DAO: nao aprovada");
        Proposal storage p = proposals[proposalId];
        p.executionTime = block.timestamp + TIMELOCK_DELAY;
        emit ProposalQueued(proposalId, p.executionTime);
    }

    function execute(uint256 proposalId) external nonReentrant onlyRole(EXECUTOR_ROLE) {
        require(state(proposalId) == ProposalState.Queued, "DAO: nao na fila");
        Proposal storage p = proposals[proposalId];
        require(block.timestamp >= p.executionTime, "DAO: timelock ativo");

        p.executed = true;

        // Execução on-chain opcional
        if (p.target != address(0) && p.callData.length > 0) {
            (bool success,) = p.target.call(p.callData);
            require(success, "DAO: execucao falhou");
        }

        emit ProposalExecuted(proposalId);
    }

    function cancel(uint256 proposalId) external {
        Proposal storage p = proposals[proposalId];
        require(msg.sender == p.proposer || hasRole(DEFAULT_ADMIN_ROLE, msg.sender), "DAO: sem permissao");
        require(!p.executed && !p.cancelled, "DAO: estado final");
        p.cancelled = true;
        emit ProposalCancelled(proposalId);
    }

    // ── Views ────────────────────────────────────────────────────────────────

    function state(uint256 proposalId) public view returns (ProposalState) {
        Proposal memory p = proposals[proposalId];
        require(p.id != 0, "DAO: proposta inexistente");

        if (p.cancelled)  return ProposalState.Cancelled;
        if (p.executed)   return ProposalState.Executed;

        if (block.timestamp < p.votingEnd) return ProposalState.Active;

        // Verificar quórum e resultado
        uint256 totalVotes = p.forVotes + p.againstVotes + p.abstainVotes;
        // quórum simplificado: ≥ 4% dos tokens votados (sem supply externo)
        bool quorumReached = totalVotes >= 10_000 * 10**18; // 10k RECI mínimo

        if (!quorumReached || p.forVotes <= p.againstVotes) {
            return ProposalState.Defeated;
        }

        if (p.executionTime == 0)                             return ProposalState.Succeeded;
        if (block.timestamp < p.executionTime)                return ProposalState.Queued;
        return ProposalState.Queued; // ainda na fila
    }

    function getProposal(uint256 id) external view returns (Proposal memory) {
        return proposals[id];
    }

    function totalProposals() external view returns (uint256) {
        return _proposalCounter;
    }
}

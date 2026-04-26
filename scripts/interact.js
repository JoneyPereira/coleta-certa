/**
 * interact.js — Script de integração Web3 (ethers.js v6)
 * 
 * Demonstra as 3 ações principais do protocolo RecilaDAO:
 *   1. Registrar entrega (equivalente a "mint NFT de participação")
 *   2. Fazer stake de tokens RECI
 *   3. Criar e votar em proposta da DAO
 * 
 * Uso:
 *   node scripts/interact.js
 */

require("dotenv").config();
const { ethers } = require("ethers");
const addresses  = require("../frontend/deployedAddresses.json");

// ── ABIs mínimos ──────────────────────────────────────────────────────────

const RECI_ABI = [
  "function balanceOf(address) view returns (uint256)",
  "function approve(address spender, uint256 amount) returns (bool)",
  "function delegate(address delegatee)",
  "function getPastVotes(address, uint256) view returns (uint256)",
];

const REGISTRY_ABI = [
  "function registerDelivery(address resident, uint8 material, uint256 weightGrams, string collectionPoint, string ipfsRef) returns (uint256)",
  "function residentStats(address) view returns (uint256 totalDeliveries, uint256 totalWeightKg, uint256 totalTokensEarned, uint8 badgeLevel, bool hasBadge)",
  "event DeliveryRegistered(uint256 indexed deliveryId, address indexed resident, uint8 material, uint256 weightGrams, uint256 tokensAwarded, string collectionPoint)",
];

const STAKING_ABI = [
  "function stake(uint256 amount, uint256 lockPeriod)",
  "function getStakes(address user) view returns (tuple(uint256 amount, uint256 stakedAt, uint256 lockPeriod, uint256 ethPriceAtStake, bool withdrawn)[])",
  "function currentAprBps() view returns (uint256)",
  "function getEthPrice() view returns (uint256)",
  "function calculateReward(address, uint256) view returns (uint256)",
];

const DAO_ABI = [
  "function propose(string title, string description, uint8 category, address target, bytes callData) returns (uint256)",
  "function castVote(uint256 proposalId, uint8 support)",
  "function state(uint256 proposalId) view returns (uint8)",
  "function getProposal(uint256 id) view returns (tuple(uint256 id, address proposer, string title, string description, uint8 category, uint256 createdAt, uint256 snapshotBlock, uint256 votingStart, uint256 votingEnd, uint256 executionTime, uint256 forVotes, uint256 againstVotes, uint256 abstainVotes, bool executed, bool cancelled, address target, bytes callData))",
  "function totalProposals() view returns (uint256)",
];

// ── Setup ─────────────────────────────────────────────────────────────────

async function setup() {
  const provider = new ethers.JsonRpcProvider(
    process.env.SEPOLIA_RPC_URL || "http://localhost:8545"
  );
  const wallet = new ethers.Wallet(process.env.PRIVATE_KEY, provider);
  
  const reciToken = new ethers.Contract(addresses.contracts.ReciToken, RECI_ABI, wallet);
  const registry  = new ethers.Contract(addresses.contracts.RecyclingRegistry, REGISTRY_ABI, wallet);
  const staking   = new ethers.Contract(addresses.contracts.ReciStaking, STAKING_ABI, wallet);
  const dao       = new ethers.Contract(addresses.contracts.RecilaDAO, DAO_ABI, wallet);

  return { wallet, provider, reciToken, registry, staking, dao };
}

// ── 1. Registrar entrega e obter tokens + badge ───────────────────────────

async function demonstrarEntrega({ wallet, registry }) {
  console.log("\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
  console.log("📦 AÇÃO 1 — Registrar Entrega de Reciclável");
  console.log("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");

  // MaterialType.PET = 0, peso 2.5kg = 2500g
  const tx = await registry.registerDelivery(
    wallet.address,       // residente
    0,                    // MaterialType.PET
    2500,                 // 2500g = 2.5kg
    "PONTO_A_CENTRO",     // ponto de coleta
    "ipfs://QmEvidencia123" // referência IPFS foto/comprovante
  );

  console.log("   Tx enviada:", tx.hash);
  const receipt = await tx.wait();
  console.log("   ✅ Confirmada no bloco:", receipt.blockNumber);

  // Buscar evento
  const iface  = new ethers.Interface(REGISTRY_ABI);
  const events = receipt.logs.map(log => { try { return iface.parseLog(log); } catch { return null; } }).filter(Boolean);
  const ev     = events.find(e => e.name === "DeliveryRegistered");
  
  if (ev) {
    console.log(`   ID da entrega : #${ev.args.deliveryId}`);
    console.log(`   Material      : PET`);
    console.log(`   Peso          : ${ev.args.weightGrams / 1000}kg`);
    console.log(`   RECI ganhos   : ${ethers.formatEther(ev.args.tokensAwarded)} RECI`);
  }

  // Stats do residente
  const stats = await registry.residentStats(wallet.address);
  console.log(`\n   📊 Stats do morador:`);
  console.log(`      Entregas totais  : ${stats.totalDeliveries}`);
  console.log(`      Peso total (kg)  : ${stats.totalWeightKg}`);
  console.log(`      RECI acumulados  : ${ethers.formatEther(stats.totalTokensEarned)}`);
  console.log(`      Nível de badge   : ${["Iniciante","Ativo","Campeão","Eco-Herói"][stats.badgeLevel]}`);
}

// ── 2. Stake de tokens RECI ───────────────────────────────────────────────

async function demonstrarStaking({ wallet, reciToken, staking }) {
  console.log("\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
  console.log("💰 AÇÃO 2 — Stake de Tokens RECI");
  console.log("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");

  // Verificar APR atual (baseado no preço ETH/USD via Chainlink)
  const aprBps   = await staking.currentAprBps();
  const ethPrice = await staking.getEthPrice();
  console.log(`   ETH/USD atual : $${Number(ethPrice) / 1e8}`);
  console.log(`   APR atual     : ${Number(aprBps) / 100}%`);

  const amount = ethers.parseEther("500"); // stake 500 RECI
  const LOCK_90 = 90 * 24 * 60 * 60;      // 90 dias em segundos

  // Aprovar staking contract
  console.log("   Aprovando tokens...");
  const approveTx = await reciToken.approve(await staking.getAddress(), amount);
  await approveTx.wait();

  // Fazer stake
  console.log("   Fazendo stake de 500 RECI por 90 dias...");
  const stakeTx = await staking.stake(amount, LOCK_90);
  const receipt = await stakeTx.wait();
  console.log("   ✅ Stake confirmado:", receipt.hash);

  // Exibir stakes do usuário
  const stakes = await staking.getStakes(wallet.address);
  for (let i = 0; i < stakes.length; i++) {
    const s = stakes[i];
    if (!s.withdrawn) {
      const reward = await staking.calculateReward(wallet.address, i);
      console.log(`\n   📌 Stake #${i}:`);
      console.log(`      Valor      : ${ethers.formatEther(s.amount)} RECI`);
      console.log(`      Lock       : ${Number(s.lockPeriod) / 86400} dias`);
      console.log(`      Recompensa : ${ethers.formatEther(reward)} RECI (acumulada)`);
    }
  }
}

// ── 3. Criar proposta e votar na DAO ─────────────────────────────────────

async function demonstrarDAO({ wallet, reciToken, dao }) {
  console.log("\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
  console.log("🏛️  AÇÃO 3 — Governança DAO");
  console.log("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");

  // Delegar votos para si mesmo (necessário para ERC20Votes)
  console.log("   Delegando votos para si mesmo...");
  const delegateTx = await reciToken.delegate(wallet.address);
  await delegateTx.wait();

  // Criar proposta
  console.log("   Criando proposta: Aumentar recompensa por reciclagem de eletrônicos...");
  const proposeTx = await dao.propose(
    "Aumentar recompensa por e-lixo",
    "Proposta para aumentar de 50 para 75 RECI por kg de eletrônicos reciclados, incentivando descarte correto de equipamentos.",
    2, // ProposalCategory.ValidarCooperativa
    ethers.ZeroAddress, // sem execução on-chain
    "0x"
  );
  const propReceipt = await proposeTx.wait();
  const totalProposals = await dao.totalProposals();
  const proposalId = totalProposals;
  console.log(`   ✅ Proposta #${proposalId} criada`);

  // Verificar estado
  const estado = await dao.state(proposalId);
  const estados = ["Pending","Active","Defeated","Succeeded","Queued","Executed","Cancelled"];
  console.log(`   Estado atual  : ${estados[estado]}`);

  // Votar (support=1 = Favor)
  console.log("   Votando a FAVOR da proposta...");
  const voteTx = await dao.castVote(proposalId, 1);
  const voteReceipt = await voteTx.wait();
  console.log("   ✅ Voto registrado:", voteReceipt.hash);

  // Detalhes da proposta
  const proposal = await dao.getProposal(proposalId);
  console.log(`\n   📊 Resultado da votação:`);
  console.log(`      A favor   : ${ethers.formatEther(proposal.forVotes)} RECI`);
  console.log(`      Contra    : ${ethers.formatEther(proposal.againstVotes)} RECI`);
  console.log(`      Abstenção : ${ethers.formatEther(proposal.abstainVotes)} RECI`);
  const vEnd = new Date(Number(proposal.votingEnd) * 1000);
  console.log(`      Votação encerra: ${vEnd.toLocaleDateString("pt-BR")}`);
}

// ── Main ──────────────────────────────────────────────────────────────────

async function main() {
  console.log("\n╔══════════════════════════════════════════════════════╗");
  console.log("║        🌍 RecilaDAO — Demonstração Web3              ║");
  console.log("╚══════════════════════════════════════════════════════╝");

  const ctx = await setup();
  console.log(`\nCarteira  : ${ctx.wallet.address}`);
  const balance = await ctx.reciToken.balanceOf(ctx.wallet.address);
  console.log(`Saldo RECI: ${ethers.formatEther(balance)} RECI`);

  await demonstrarEntrega(ctx);
  await demonstrarStaking(ctx);
  await demonstrarDAO(ctx);

  console.log("\n╔══════════════════════════════════════════════════════╗");
  console.log("║  ✅ Demonstração concluída com sucesso!               ║");
  console.log("╚══════════════════════════════════════════════════════╝\n");
}

main().catch(console.error);

// scripts/deploy.js
const hre = require("hardhat");
const { ethers } = hre;

/**
 * Deploy completo do protocolo RecilaDAO na Sepolia.
 *
 * Ordem de deploy:
 *   1. ReciToken      (ERC-20)
 *   2. RecyclerBadge  (ERC-721)
 *   3. RecyclingRegistry (contrato central)
 *   4. ReciStaking    (staking + oráculo)
 *   5. RecilaDAO      (governança)
 *   6. Configuração de roles e pontos de coleta iniciais
 */

// Chainlink ETH/USD na Sepolia
const CHAINLINK_ETH_USD_SEPOLIA = "0x694AA1769357215DE4FAC081bf1f309aDC325306";

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("\n🌱 RecilaDAO — Deploy na Sepolia");
  console.log("────────────────────────────────────────");
  console.log("Deployer:", deployer.address);
  console.log("Saldo:   ", ethers.formatEther(await ethers.provider.getBalance(deployer.address)), "ETH\n");

  // ── 1. ReciToken ─────────────────────────────────────────────────────────
  console.log("📦 [1/5] Deployando ReciToken (RECI)...");
  const ReciToken = await ethers.getContractFactory("ReciToken");
  const reciToken = await ReciToken.deploy(deployer.address);
  await reciToken.waitForDeployment();
  console.log("   ✅ ReciToken:", await reciToken.getAddress());

  // ── 2. RecyclerBadge ─────────────────────────────────────────────────────
  console.log("🏅 [2/5] Deployando RecyclerBadge (RBADGE)...");
  const RecyclerBadge = await ethers.getContractFactory("RecyclerBadge");
  const badge = await RecyclerBadge.deploy(deployer.address);
  await badge.waitForDeployment();
  console.log("   ✅ RecyclerBadge:", await badge.getAddress());

  // ── 3. RecyclingRegistry ─────────────────────────────────────────────────
  console.log("📋 [3/5] Deployando RecyclingRegistry...");
  const RecyclingRegistry = await ethers.getContractFactory("RecyclingRegistry");
  const registry = await RecyclingRegistry.deploy(
    await reciToken.getAddress(),
    await badge.getAddress(),
    deployer.address
  );
  await registry.waitForDeployment();
  console.log("   ✅ RecyclingRegistry:", await registry.getAddress());

  // ── 4. ReciStaking ───────────────────────────────────────────────────────
  console.log("💰 [4/5] Deployando ReciStaking...");
  const ReciStaking = await ethers.getContractFactory("ReciStaking");
  const staking = await ReciStaking.deploy(
    await reciToken.getAddress(),
    CHAINLINK_ETH_USD_SEPOLIA,
    deployer.address
  );
  await staking.waitForDeployment();
  console.log("   ✅ ReciStaking:", await staking.getAddress());

  // ── 5. RecilaDAO ─────────────────────────────────────────────────────────
  console.log("🏛️  [5/5] Deployando RecilaDAO...");
  const RecilaDAO = await ethers.getContractFactory("RecilaDAO");
  const dao = await RecilaDAO.deploy(
    await reciToken.getAddress(),
    deployer.address
  );
  await dao.waitForDeployment();
  console.log("   ✅ RecilaDAO:", await dao.getAddress());

  // ── Configuração de roles ─────────────────────────────────────────────────
  console.log("\n⚙️  Configurando roles e permissões...");

  const MINTER_ROLE   = ethers.keccak256(ethers.toUtf8Bytes("MINTER_ROLE"));
  const COLLECTOR_ROLE = ethers.keccak256(ethers.toUtf8Bytes("COLLECTOR_ROLE"));

  // RecyclingRegistry pode emitir RECI
  await reciToken.grantRole(MINTER_ROLE, await registry.getAddress());
  console.log("   ✅ Registry com MINTER_ROLE no ReciToken");

  // RecyclingRegistry pode emitir badges
  await badge.grantRole(MINTER_ROLE, await registry.getAddress());
  console.log("   ✅ Registry com MINTER_ROLE no RecyclerBadge");

  // Adicionar pontos de coleta iniciais
  const pontos = ["PONTO_A_CENTRO", "PONTO_B_NORTE", "PONTO_C_SUL", "PONTO_D_LESTE", "ECOPONTO_PRINCIPAL"];
  for (const ponto of pontos) {
    await registry.addCollectionPoint(ponto);
    console.log(`   ✅ Ponto de coleta adicionado: ${ponto}`);
  }

  // Fundar recompensas de staking (1M RECI)
  const fundAmount = ethers.parseEther("1000000");
  await reciToken.mint(deployer.address, fundAmount, "Fundo inicial de recompensas");
  await reciToken.approve(await staking.getAddress(), fundAmount);
  await staking.fundRewards(fundAmount);
  console.log("   ✅ Staking fundado com 1.000.000 RECI");

  // ── Resumo final ──────────────────────────────────────────────────────────
  const network = await ethers.provider.getNetwork();
  const explorerBase = network.chainId === 11155111n
    ? "https://sepolia.etherscan.io/address"
    : "local";

  console.log("\n");
  console.log("╔══════════════════════════════════════════════════════════════╗");
  console.log("║              🌍 RECICLADAO — DEPLOY CONCLUÍDO                ║");
  console.log("╠══════════════════════════════════════════════════════════════╣");
  console.log(`║ ReciToken (RECI)     : ${await reciToken.getAddress()}  ║`);
  console.log(`║ RecyclerBadge (RBDG) : ${await badge.getAddress()}  ║`);
  console.log(`║ RecyclingRegistry    : ${await registry.getAddress()}  ║`);
  console.log(`║ ReciStaking          : ${await staking.getAddress()}  ║`);
  console.log(`║ RecilaDAO (Gov)      : ${await dao.getAddress()}  ║`);
  console.log("╚══════════════════════════════════════════════════════════════╝");
  console.log(`\n🔍 Explorer: ${explorerBase}/<endereço>\n`);

  // Salvar endereços para o frontend
  const deployData = {
    network: network.chainId.toString(),
    deployedAt: new Date().toISOString(),
    contracts: {
      ReciToken: await reciToken.getAddress(),
      RecyclerBadge: await badge.getAddress(),
      RecyclingRegistry: await registry.getAddress(),
      ReciStaking: await staking.getAddress(),
      RecilaDAO: await dao.getAddress(),
    },
    chainlink: {
      ETH_USD: CHAINLINK_ETH_USD_SEPOLIA,
    },
  };

  const fs = require("fs");
  fs.writeFileSync(
    "./frontend/deployedAddresses.json",
    JSON.stringify(deployData, null, 2)
  );
  console.log("📄 Endereços salvos em frontend/deployedAddresses.json");
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error("❌ Erro no deploy:", err);
    process.exit(1);
  });

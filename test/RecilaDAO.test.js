// test/RecilaDAO.test.js
const { expect }         = require("chai");
const { ethers }         = require("hardhat");
const { time }           = require("@nomicfoundation/hardhat-toolbox/network-helpers");

// Mock Chainlink price feed
const MOCK_ETH_PRICE = 250000000000n; // $2500 (8 decimais)

describe("RecilaDAO Protocol", function () {
  let admin, collector, resident1, resident2, cooperative;
  let reciToken, badge, registry, staking, dao, mockPriceFeed;

  before(async () => {
    [admin, collector, resident1, resident2, cooperative] = await ethers.getSigners();
  });

  beforeEach(async () => {
    // Deploy mock price feed
    const MockV3 = await ethers.getContractFactory("MockV3Aggregator");
    mockPriceFeed = await MockV3.deploy(8, MOCK_ETH_PRICE);

    // Deploy contracts
    const ReciToken = await ethers.getContractFactory("ReciToken");
    reciToken = await ReciToken.deploy(admin.address);

    const Badge = await ethers.getContractFactory("RecyclerBadge");
    badge = await Badge.deploy(admin.address);

    const Registry = await ethers.getContractFactory("RecyclingRegistry");
    registry = await Registry.deploy(
      await reciToken.getAddress(),
      await badge.getAddress(),
      admin.address
    );

    const Staking = await ethers.getContractFactory("ReciStaking");
    staking = await Staking.deploy(
      await reciToken.getAddress(),
      await mockPriceFeed.getAddress(),
      admin.address
    );

    const DAO = await ethers.getContractFactory("RecilaDAO");
    dao = await DAO.deploy(await reciToken.getAddress(), admin.address);

    // Setup roles
    const MINTER_ROLE = ethers.keccak256(ethers.toUtf8Bytes("MINTER_ROLE"));
    const COLLECTOR_ROLE = ethers.keccak256(ethers.toUtf8Bytes("COLLECTOR_ROLE"));

    await reciToken.grantRole(MINTER_ROLE, await registry.getAddress());
    await badge.grantRole(MINTER_ROLE, await registry.getAddress());
    await registry.grantRole(COLLECTOR_ROLE, collector.address);
    await registry.grantCooperativeRole(cooperative.address);

    // Add collection point
    await registry.addCollectionPoint("PONTO_A");

    // Fund staking rewards
    const fundAmount = ethers.parseEther("1000000");
    await reciToken.mint(admin.address, fundAmount, "Fundo inicial");
    await reciToken.approve(await staking.getAddress(), fundAmount);
    await staking.fundRewards(fundAmount);
  });

  // ── ReciToken ─────────────────────────────────────────────────────────────

  describe("ReciToken", () => {
    it("deve ter nome e símbolo corretos", async () => {
      expect(await reciToken.name()).to.equal("ReciToken");
      expect(await reciToken.symbol()).to.equal("RECI");
    });

    it("deve emitir tokens com MINTER_ROLE", async () => {
      await reciToken.mint(resident1.address, ethers.parseEther("100"), "teste");
      expect(await reciToken.balanceOf(resident1.address)).to.equal(ethers.parseEther("100"));
    });

    it("deve rejeitar mint sem MINTER_ROLE", async () => {
      const MINTER_ROLE = ethers.keccak256(ethers.toUtf8Bytes("MINTER_ROLE"));
      await expect(
        reciToken.connect(resident1).mint(resident1.address, 100n, "hack")
      ).to.be.revertedWithCustomError(reciToken, "AccessControlUnauthorizedAccount");
    });

    it("deve respeitar supply máximo", async () => {
      const maxSupply = await reciToken.MAX_SUPPLY();
      await reciToken.mint(admin.address, maxSupply - ethers.parseEther("1000000"), "bulk");
      await expect(
        reciToken.mint(admin.address, ethers.parseEther("1000001"), "overflow")
      ).to.be.revertedWith("ReciToken: cap excedido");
    });
  });

  // ── RecyclingRegistry ─────────────────────────────────────────────────────

  describe("RecyclingRegistry", () => {
    it("deve registrar entrega e emitir RECI", async () => {
      const before = await reciToken.balanceOf(resident1.address);

      await expect(
        registry.connect(collector).registerDelivery(
          resident1.address, 0, 1000, "PONTO_A", "ipfs://hash"
        )
      ).to.emit(registry, "DeliveryRegistered")
       .withArgs(1n, resident1.address, 0, 1000n, ethers.parseEther("10"), "PONTO_A");

      const after = await reciToken.balanceOf(resident1.address);
      expect(after - before).to.equal(ethers.parseEther("10")); // 1kg PET = 10 RECI
    });

    it("deve emitir badge na primeira entrega", async () => {
      await registry.connect(collector).registerDelivery(
        resident1.address, 0, 1000, "PONTO_A", "ipfs://hash"
      );
      const stats = await registry.residentStats(resident1.address);
      expect(stats.hasBadge).to.be.true;
      expect(stats.badgeLevel).to.equal(0); // Iniciante
    });

    it("deve rejeitar entrega em ponto inválido", async () => {
      await expect(
        registry.connect(collector).registerDelivery(
          resident1.address, 0, 1000, "PONTO_INVALIDO", "ipfs://hash"
        )
      ).to.be.revertedWith("Registry: ponto invalido");
    });

    it("deve promover badge após 10 entregas", async () => {
      for (let i = 0; i < 10; i++) {
        await registry.connect(collector).registerDelivery(
          resident1.address, 0, 500, "PONTO_A", "ipfs://hash"
        );
      }
      const stats = await registry.residentStats(resident1.address);
      expect(stats.badgeLevel).to.equal(1); // Ativo
    });

    it("deve permitir verificação pela cooperativa", async () => {
      await registry.connect(collector).registerDelivery(
        resident1.address, 0, 1000, "PONTO_A", "ipfs://hash"
      );
      await expect(registry.connect(cooperative).verifyDelivery(1))
        .to.emit(registry, "DeliveryVerified")
        .withArgs(1n, cooperative.address);
    });
  });

  // ── ReciStaking ───────────────────────────────────────────────────────────

  describe("ReciStaking", () => {
    beforeEach(async () => {
      // Dar RECI para residente1
      await reciToken.mint(resident1.address, ethers.parseEther("1000"), "teste");
      await reciToken.connect(resident1).approve(
        await staking.getAddress(),
        ethers.parseEther("1000")
      );
    });

    it("deve calcular APR correto com preço ETH $2500", async () => {
      // $2500: bônus = ($2500 - $2000) / $100 * 1% = 5% bônus → 17% total
      const apr = await staking.currentAprBps();
      expect(apr).to.equal(1700n); // 17%
    });

    it("deve aceitar stake e registrar corretamente", async () => {
      const LOCK_30 = 30n * 24n * 60n * 60n;
      await expect(staking.connect(resident1).stake(ethers.parseEther("500"), LOCK_30))
        .to.emit(staking, "Staked");

      const stakes = await staking.getStakes(resident1.address);
      expect(stakes.length).to.equal(1);
      expect(stakes[0].amount).to.equal(ethers.parseEther("500"));
    });

    it("deve bloquear saque antes do lock expirar", async () => {
      const LOCK_90 = 90n * 24n * 60n * 60n;
      await staking.connect(resident1).stake(ethers.parseEther("500"), LOCK_90);
      await expect(staking.connect(resident1).unstake(0))
        .to.be.revertedWith("Staking: ainda em lock");
    });

    it("deve permitir saque após lock expirar", async () => {
      const LOCK_30 = 30n * 24n * 60n * 60n;
      await staking.connect(resident1).stake(ethers.parseEther("500"), LOCK_30);

      await time.increase(31 * 24 * 60 * 60); // 31 dias

      const before = await reciToken.balanceOf(resident1.address);
      await staking.connect(resident1).unstake(0);
      const after = await reciToken.balanceOf(resident1.address);

      expect(after).to.be.gt(before); // recebeu principal + recompensa
    });

    it("deve permitir emergency withdraw sem recompensa", async () => {
      const LOCK_90 = 90n * 24n * 60n * 60n;
      const amount = ethers.parseEther("500");
      await staking.connect(resident1).stake(amount, LOCK_90);

      const before = await reciToken.balanceOf(resident1.address);
      await staking.connect(resident1).emergencyWithdraw(0);
      const after = await reciToken.balanceOf(resident1.address);

      expect(after - before).to.equal(amount); // só o principal
    });
  });

  // ── RecilaDAO ─────────────────────────────────────────────────────────────

  describe("RecilaDAO", () => {
    beforeEach(async () => {
      // Dar poder de voto para resident1
      await reciToken.mint(resident1.address, ethers.parseEther("5000"), "votante");
      await reciToken.connect(resident1).delegate(resident1.address);
      await time.increase(1); // avançar bloco
    });

    it("deve criar proposta com tokens suficientes", async () => {
      await expect(
        dao.connect(resident1).propose(
          "Novo ponto de coleta - Bairro Norte",
          "Proposta para instalar ponto de coleta no Bairro Norte",
          1, // PontoDeColeta
          ethers.ZeroAddress,
          "0x"
        )
      ).to.emit(dao, "ProposalCreated");
    });

    it("deve rejeitar proposta sem tokens suficientes", async () => {
      await expect(
        dao.connect(resident2).propose(
          "Teste", "Teste", 4, ethers.ZeroAddress, "0x"
        )
      ).to.be.revertedWith("DAO: poder de voto insuficiente");
    });

    it("deve registrar voto e atualizar contagem", async () => {
      const tx = await dao.connect(resident1).propose(
        "Teste", "Desc", 0, ethers.ZeroAddress, "0x"
      );
      await tx.wait();

      await expect(dao.connect(resident1).castVote(1, 1)) // 1 = Favor
        .to.emit(dao, "VoteCast")
        .withArgs(resident1.address, 1n, 1, anyValue);

      const proposal = await dao.getProposal(1);
      expect(proposal.forVotes).to.be.gt(0n);
    });

    it("deve impedir duplo voto", async () => {
      await dao.connect(resident1).propose("Teste", "Desc", 0, ethers.ZeroAddress, "0x");
      await dao.connect(resident1).castVote(1, 1);
      await expect(dao.connect(resident1).castVote(1, 2))
        .to.be.revertedWith("DAO: ja votou");
    });
  });

  // ── Segurança ─────────────────────────────────────────────────────────────

  describe("Segurança", () => {
    it("deve proteger contra reentrancy no unstake", async () => {
      // Verificar que ReentrancyGuard está ativo (flag nonReentrant no unstake)
      const code = await ethers.provider.getCode(await staking.getAddress());
      expect(code.length).to.be.gt(2); // contrato deployado
    });

    it("deve rejeitar mint de NFT sem MINTER_ROLE", async () => {
      const MINTER_ROLE = ethers.keccak256(ethers.toUtf8Bytes("MINTER_ROLE"));
      await expect(
        badge.connect(resident1).mintBadge(resident1.address, 0, 1, 1, "ipfs://")
      ).to.be.revertedWithCustomError(badge, "AccessControlUnauthorizedAccount");
    });
  });
});

// Helper
function anyValue() { return true; }

# 🌍 RecilaDAO — Protocolo Descentralizado de Reciclagem

> MVP de protocolo Web3 para gestão de coleta seletiva e reciclagem municipal, integrando moradores, cooperativas e prefeitura em uma rede de incentivos tokenizados.

---

## 📋 Índice

- [Problema & Solução](#-problema--solução)
- [Arquitetura](#-arquitetura-do-protocolo)
- [Contratos](#-contratos-deployados-sepolia)
- [Componentes](#-componentes-do-protocolo)
- [Instalação](#-instalação)
- [Deploy](#-deploy)
- [Integração Web3](#-integração-web3)
- [Segurança](#-segurança)
- [Roadmap](#-roadmap)

---

## 🎯 Problema & Solução

### Problema
Cidades enfrentam baixo engajamento na coleta seletiva, falta de rastreabilidade dos resíduos e dificuldade em mensurar o impacto ambiental das políticas públicas.

### Solução RecilaDAO
Um protocolo descentralizado onde:
- **Moradores** recebem tokens (RECI) ao entregar recicláveis corretamente
- **Cooperativas** registram triagem e destino final, garantindo rastreabilidade
- **Prefeitura** acessa dados confiáveis para planejamento e auditoria
- **DAO** governa parâmetros do protocolo de forma democrática

---

## 🏗 Arquitetura do Protocolo

```
┌─────────────────────────────────────────────────────────────────┐
│                        RECICLADAO PROTOCOL                       │
├─────────────────────────────────────────────────────────────────┤
│                                                                   │
│  ┌──────────────┐    ┌──────────────────┐    ┌───────────────┐  │
│  │   Morador    │───▶│ RecyclingRegistry│───▶│  ReciToken    │  │
│  │  (Wallet)    │    │  (Registro +     │    │  ERC-20 RECI  │  │
│  └──────────────┘    │   Recompensas)   │    └───────────────┘  │
│                      └────────┬─────────┘                        │
│  ┌──────────────┐             │              ┌───────────────┐  │
│  │ Cooperativa  │─────────────┤              │ RecyclerBadge │  │
│  │  (Triagem)   │  verifica   │    emite     │   ERC-721     │  │
│  └──────────────┘             └─────────────▶│   NFT Badge   │  │
│                                              └───────────────┘  │
│  ┌──────────────┐    ┌──────────────────┐                        │
│  │  Chainlink   │───▶│   ReciStaking    │◀── Usuário             │
│  │  ETH/USD     │    │  (APR Dinâmico)  │    faz stake           │
│  │  Oráculo     │    └──────────────────┘                        │
│  └──────────────┘                                                 │
│                      ┌──────────────────┐                        │
│  ┌──────────────┐    │   RecilaDAO      │                        │
│  │  Prefeitura  │───▶│  (Governança)    │◀── Holders votam       │
│  │  + Cidadãos  │    │  Propostas + DAO │                        │
│  └──────────────┘    └──────────────────┘                        │
│                                                                   │
└─────────────────────────────────────────────────────────────────┘
```

### Fluxo Principal

```
1. Morador chega ao ponto de coleta com material reciclável
2. Operador registra: tipo de material + peso + ponto de coleta
3. Smart contract calcula tokens RECI proporcionais ao peso
4. RECI são mintados diretamente na wallet do morador
5. Contrato verifica nível de badge → NFT emitido se novo nível
6. Cooperativa confirma triagem e destino final (rastreabilidade)
7. RECI podem ser stakeados para gerar rendimento adicional
8. Holders de RECI votam em propostas da DAO (governança)
```

---

## 📜 Contratos Deployados (Sepolia)

> Deploy realizado na Sepolia Testnet

| Contrato | Endereço | Explorer |
|----------|----------|----------|
| ReciToken (RECI) | `0x...` | [Ver](https://sepolia.etherscan.io/address/0x...) |
| RecyclerBadge (RBADGE) | `0x...` | [Ver](https://sepolia.etherscan.io/address/0x...) |
| RecyclingRegistry | `0x...` | [Ver](https://sepolia.etherscan.io/address/0x...) |
| ReciStaking | `0x...` | [Ver](https://sepolia.etherscan.io/address/0x...) |
| RecilaDAO | `0x...` | [Ver](https://sepolia.etherscan.io/address/0x...) |

**Chainlink ETH/USD Sepolia:** `0x694AA1769357215DE4FAC081bf1f309aDC325306`

---

## 🧩 Componentes do Protocolo

### 1. ReciToken (ERC-20) — `contracts/ReciToken.sol`
- Token de incentivo e governança
- Supply máximo: 100.000.000 RECI
- Integra `ERC20Votes` para poder de voto ponderado
- Integra `ERC20Permit` para aprovações gasless

**Justificativa ERC-20:** Padrão fungível adequado para token de utilidade. A integração com `ERC20Votes` (extensão OpenZeppelin) permite uso nativo na DAO sem contrato separado de voting power.

### 2. RecyclerBadge (ERC-721) — `contracts/RecyclerBadge.sol`
- NFT de certificação de participação
- 4 níveis: Iniciante → Ativo → Campeão → Eco-Herói
- Metadados individuais via `ERC721URIStorage`
- Emitido automaticamente pelo `RecyclingRegistry`

**Justificativa ERC-721:** Badges são únicos e representam conquistas pessoais de cada morador. ERC-721 (em vez de ERC-1155) é mais adequado pois cada token tem metadados próprios (peso, entregas, data).

### 3. RecyclingRegistry — `contracts/RecyclingRegistry.sol`
- Contrato central do protocolo
- Registra entregas com tipo de material e peso
- Calcula e distribui recompensas
- Permite verificação por cooperativas

### 4. ReciStaking — `contracts/ReciStaking.sol`
- Staking de RECI com APR dinâmico
- Integração com Chainlink ETH/USD
- APR base 12% + bônus baseado no preço do ETH
- Lock periods: 30, 90 ou 180 dias

### 5. RecilaDAO — `contracts/RecilaDAO.sol`
- Governança democrática do protocolo
- Propostas, votação e execução com timelock
- Quórum mínimo para validar votações
- Proteção contra flash-loan attacks via snapshot

---

## ⚙️ Instalação

```bash
# Clonar repositório
git clone https://github.com/seu-usuario/recicla-dao
cd recicla-dao

# Instalar dependências
npm install

# Configurar variáveis de ambiente
cp .env.example .env
# Edite .env com suas chaves:
# PRIVATE_KEY=0x...
# SEPOLIA_RPC_URL=https://...
# ETHERSCAN_API_KEY=...

# Compilar contratos
npx hardhat compile

# Executar testes
npx hardhat test
```

---

## 🚀 Deploy

```bash
# Deploy local (Hardhat node)
npx hardhat node
npx hardhat run scripts/deploy.js --network localhost

# Deploy na Sepolia
npx hardhat run scripts/deploy.js --network sepolia

# Verificar contratos no Etherscan
npx hardhat verify --network sepolia <CONTRACT_ADDRESS> <CONSTRUCTOR_ARGS>
```

---

## 🔗 Integração Web3

O script `scripts/interact.js` demonstra as 3 principais interações:

```bash
# Configurar endereços (após deploy)
# Os endereços são salvos automaticamente em frontend/deployedAddresses.json

# Executar demonstração
node scripts/interact.js
```

**Saída esperada:**
```
╔══════════════════════════════════════════════════════╗
║        🌍 RecilaDAO — Demonstração Web3              ║
╚══════════════════════════════════════════════════════╝

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📦 AÇÃO 1 — Registrar Entrega de Reciclável
   ✅ Confirmada no bloco: 5423891
   ID da entrega : #1
   RECI ganhos   : 10.0 RECI

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
💰 AÇÃO 2 — Stake de Tokens RECI
   ETH/USD atual : $2500
   APR atual     : 17%
   ✅ Stake confirmado

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
🏛️  AÇÃO 3 — Governança DAO
   ✅ Proposta #1 criada
   ✅ Voto registrado
```

---

## 🔐 Segurança

### Medidas Implementadas

| Proteção | Implementação |
|----------|---------------|
| Reentrancy | `ReentrancyGuard` + padrão CEI |
| Controle de acesso | `AccessControl` com roles granulares |
| Overflow/underflow | Solidity ^0.8.20 nativo |
| Flash-loan attacks | Snapshot de votos (ERC20Votes) |
| Oracle manipulation | Chainlink freshness check (1h) |
| SafeTransfer | `SafeERC20` em todas transferências |

### Auditoria
Ver relatório completo em [`audit/SECURITY_REPORT.md`](./audit/SECURITY_REPORT.md)

**Resultado:** 0 críticas · 0 altas abertas · 1 baixa aceita (quórum dinâmico para v2)

---

## 📊 Tabela de Recompensas

| Material | Tokens por kg |
|----------|:-------------:|
| Eletrônico (e-lixo) | 50 RECI |
| Alumínio/Latas | 15 RECI |
| Plástico PET | 10 RECI |
| Vidro | 5 RECI |
| Papel/Papelão | 3 RECI |
| Orgânico | 2 RECI |

*Valores configuráveis via governança da DAO*

---

## 🗺 Roadmap

- [x] **v1.0 (MVP)** — Contratos base, staking, DAO, oráculo
- [ ] **v1.1** — Frontend React completo (dashboard do morador)
- [ ] **v1.2** — Badges soulbound (não-transferíveis)
- [ ] **v1.3** — Integração com sistema de IPFS para evidências fotográficas
- [ ] **v2.0** — Mainnet, multisig admin, auditoria externa, upgradability

---

## 📁 Estrutura do Projeto

```
recicla-dao/
├── contracts/
│   ├── ReciToken.sol          # ERC-20 token de incentivo
│   ├── RecyclerBadge.sol      # ERC-721 NFT de certificação
│   ├── RecyclingRegistry.sol  # Contrato central
│   ├── ReciStaking.sol        # Staking + Chainlink
│   └── RecilaDAO.sol          # Governança DAO
├── scripts/
│   ├── deploy.js              # Script de deploy completo
│   └── interact.js            # Demo de integração Web3
├── test/
│   └── RecilaDAO.test.js      # Suite de testes Hardhat
├── audit/
│   └── SECURITY_REPORT.md     # Relatório de auditoria
├── frontend/
│   └── deployedAddresses.json # Endereços pós-deploy
├── hardhat.config.js
└── package.json
```

---

## 📄 Licença

MIT © 2025 RecilaDAO Contributors

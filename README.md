<div align="center">
  <!-- Animated Header -->
  <img src="https://readme-typing-svg.herokuapp.com?font=Fira+Code&weight=600&size=40&duration=3000&pause=1000&color=315DA8&center=true&vCenter=true&width=600&height=80&lines=Welcome+to+1Wallet;Your+Financial+World,+Unified;Track.+Manage.+Grow." alt="Typing SVG" />
  
  <br/>
  
  <img src="https://raw.githubusercontent.com/joelpjoji-mns/1wallet/main/assets/brand/icon.png" width="150" height="150" alt="1Wallet Logo" style="border-radius: 25%; box-shadow: 0 4px 15px rgba(0,0,0,0.6); border: 4px solid #315DA8;">
  
  <h1>💸 1Wallet 💸</h1>
  
  <p>
    <!-- Core Badges -->
    <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Made%20with-Flutter-1f425f.svg?style=for-the-badge&logo=flutter&color=02569B" alt="Flutter"></a>
    <a href="https://firebase.google.com/"><img src="https://img.shields.io/badge/Powered%20by-Firebase-ffca28?style=for-the-badge&logo=firebase&logoColor=black" alt="Firebase"></a>
    <a href="https://dart.dev"><img src="https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white" alt="Dart"></a>
    <!-- Action Badges -->
    <a href="https://github.com/joelpjoji-mns/1wallet/actions/workflows/play-store-publish.yml"><img src="https://img.shields.io/github/actions/workflow/status/joelpjoji-mns/1wallet/play-store-publish.yml?style=for-the-badge&label=Play%20Store&logo=github-actions&color=success" alt="Play Store Release Status"></a>
    <a href="https://github.com/joelpjoji-mns/1wallet"><img src="https://img.shields.io/github/repo-size/joelpjoji-mns/1wallet?style=for-the-badge&color=blueviolet" alt="Repo Size"></a>
    <br/>
    <!-- Social Badges -->
    <a href="https://github.com/joelpjoji-mns/1wallet"><img src="https://img.shields.io/github/stars/joelpjoji-mns/1wallet?style=for-the-badge&color=gold&logo=github" alt="Stars"></a>
    <a href="https://github.com/joelpjoji-mns/1wallet"><img src="https://img.shields.io/github/forks/joelpjoji-mns/1wallet?style=for-the-badge&color=lightgray&logo=github" alt="Forks"></a>
    <a href="https://github.com/joelpjoji-mns/1wallet/issues"><img src="https://img.shields.io/github/issues/joelpjoji-mns/1wallet?style=for-the-badge&color=red&logo=github" alt="Issues"></a>
  </p>
  
  <img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/rainbow.png" width="100%" alt="rainbow divider">
</div>
    <br/>

  <p align="center">
    <!-- Download Badge -->
    <a href="https://play.google.com/store/apps/details?id=com.joelpjoji.one.wallet"><img src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" height="64" alt="Get it on Google Play"></a>
  </p>

## 🚀 The Definitive Digital Wallet Experience

**1Wallet** is a meticulously crafted, secure, and unified personal finance application built for the modern era. We've taken the complexity of tracking your money and transformed it into a buttery-smooth, deeply satisfying mobile experience.

<div align="center">
  <img src="https://media3.giphy.com/media/v1.Y2lkPTc5MGI3NjExbnZucTF2ajRyd25sNDNxbHZucHJ1ZHhwbTFweGQxbjdicDRxcHlkbyZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/Lqi5HhmZWNkcxOjqZ1/giphy.gif" width="300" alt="Money Animation" style="border-radius: 15px; border: 3px solid #ffca28; box-shadow: 0 10px 20px rgba(0,0,0,0.5);">
</div>

<br/>

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/aqua.png" width="100%" alt="aqua divider">

## 🌟 Comprehensive Feature Suite

1Wallet isn't just an expense tracker; it's a full-fledged wealth management powerhouse. Here is exactly what it can do:

### 🧾 Smart Receipt Capture & OCR
Stop typing. Just take a picture. We use on-device **Google ML Kit Text Recognition** to scan your receipts, automatically extracting amounts, dates, and vendors to instantly categorize your spending.

### 💰 Intelligent Budgeting Engine
Set strict or flexible budgets for different categories. 
- **Envelope Budgeting**: Allocate funds and watch them deplete.
- **Smart Alerts**: Get notified when you hit 80% or 100% of your budget.
- **Rollover Options**: Roll over unused budget amounts to the next month.

### 💱 Global Currency & Conversion
Traveling or working with international clients?
- Supports 150+ global fiat currencies.
- Historical and real-time exchange rates.
- See your entire net worth unified into a single "Home" currency.

### 📈 Advanced Analytics & Reporting
Beautiful, interactive charts powered by **Fl_chart**. 
- **Income vs Expense** visual comparisons.
- **Category breakdown** donuts and pie charts.
- **Historical trends** over customizable date ranges.

### 🔄 Offline-First Cloud Sync Engine
Your data belongs to you, anywhere you are. Our synchronization layer leverages **Riverpod** combined with **Firebase Firestore**. 
- Add transactions in a subway with no signal.
- The app caches everything locally.
- The moment you reconnect, changes are magically propagated to the cloud and your other devices.

### 💳 Account & Card Management
Don't just track one account. Track your checking, savings, credit cards, and cash. Transfer funds between accounts seamlessly.

### 📅 Calendar & Recurring Planner
- **Financial Calendar**: A bird's-eye view of your daily spending limits and actuals.
- **Recurring Transactions**: Subscriptions sneaking up on you? The Recurring engine automatically logs your Netflix, rent, and gym bills.
- **Loan Tracking**: Track who owes you money and who you owe.

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/aqua.png" width="100%" alt="aqua divider">

## 🗺️ Application Workflows & Screen Flows

How users, devices, and AI assistants move through **1Wallet** — designed for offline-first speed, zero data loss, and deterministic ledger integrity.

### In-App Navigation & Onboarding Flow

Fresh wallets (both **Offline-Only** and **Google Sign-In**) complete profile, base currency, and **at least one account** before entering the workspace — account creation is mandatory so every transaction has a valid ledger home. There are **no automatic startup tours, coach-mark overlays, or replay popups**; the interface opens straight into your dashboard.

To explore capabilities on demand, open **Settings → Feature guides & workflows** (`/guides`). Each guide opens on a dedicated inline walkthrough page (`/guides/:guideId`) with **Play / Pause** auto-advance and isolated sample previews labelled as samples — real wallet data is never modified.

```mermaid
stateDiagram-v2
    [*] --> Startup
    Startup --> AppLockGate : Lock Enabled
    AppLockGate --> AuthChoice : Unlocked
    Startup --> AuthChoice : No Lock

    state AuthChoice {
        [*] --> OfflineMode
        [*] --> GoogleSignIn
    }

    AuthChoice --> Onboarding : Fresh Wallet
    AuthChoice --> HomeDashboard : Existing / Restored Wallet

    state Onboarding {
        [*] --> ProfileCurrency
        ProfileCurrency --> CreateFirstAccount : Mandatory (≥1 Account)
    }

    Onboarding --> HomeDashboard

    state HomeDashboard {
        [*] --> Overview
        Overview --> QuickAddTransaction
        Overview --> RecentActivity
    }

    HomeDashboard --> TransactionsList
    HomeDashboard --> CalendarAndPlans
    HomeDashboard --> LoansAndForecast
    HomeDashboard --> ReportsAnalytics
    HomeDashboard --> Settings

    Settings --> FeatureGuides : /guides & /guides/:id
    Settings --> SyncDetails : Always-Merge Sync
    Settings --> CaptureHub : SMS & Notification Rules
    Settings --> SecurityAndBackups : Biometrics & AES-256
    Settings --> MCPTokens : AI Assistant Access
```

### Transaction Creation & Ingestion Flow

Every transaction — whether entered manually, scanned from a receipt, captured from Android alerts, or created by an AI assistant via **MCP** — goes through the same strict validation (`amountMinor` integers, mandatory active `categoryId` for non-transfers, and FX calculation for cross-currency transfers).

```mermaid
flowchart TD
    A["Input Source"] --> B["Manual Entry"]
    A --> C["Receipt OCR (ML Kit)"]
    A --> D["Android SMS / Notification Capture"]
    A --> E["AI Assistant via MCP Server"]

    B --> V{"Strict Validation"}
    C --> V
    D --> R["Review & Match Queue"] --> V
    E --> V

    V -->|"Expense / Income / Adjustment"| V1["Require Valid Active categoryId"]
    V -->|"Transfer"| V2["Require counterAccountId + FX Rate"]

    V1 --> L["Immutable LedgerState (amountMinor int)"]
    V2 --> L

    L --> UI["Instant UI Update (Riverpod)"]
    L --> Disk["Encrypted Local Persistence"]
    L --> Sync["Background Cloud Sync (Always-Merge)"]

    classDef source fill:#1e3a5f,stroke:#60a5fa,color:#f8fafc,stroke-width:1.5px;
    classDef check fill:#3b2f1e,stroke:#fbbf24,color:#fef3c7,stroke-width:1.5px;
    classDef core fill:#163832,stroke:#34d399,color:#ecfdf5,stroke-width:1.5px;
    class B,C,D,E source;
    class V,V1,V2 check;
    class L,UI,Disk,Sync core;
```

### Budget & Planned Payments Lifecycle

Budgets, recurring commitments, and loans operate in integer minor units aligned with your wallet's base currency.

```mermaid
flowchart LR
    A["Define Category Budget"] --> B["Allocate Monthly Cap"]
    B --> C["Log Expenses & Planned Payments"]
    C --> D{"Threshold Check"}
    D -->|"< 80%"| C
    D -->|"80% Reached"| E["Warning Alert"]
    D -->|"100% Reached"| F["Critical Alert"]
    E --> G["Analytics & Cashflow Forecast"]
    F --> G
    G --> H["Adjust / Rollover Next Cycle"]
    H --> B

    classDef step fill:#1e293b,stroke:#94a3b8,color:#f8fafc,stroke-width:1.5px;
    classDef warn fill:#422006,stroke:#f59e0b,color:#fef3c7,stroke-width:1.5px;
    classDef alert fill:#450a0a,stroke:#ef4444,color:#fee2e2,stroke-width:1.5px;
    classDef done fill:#052e16,stroke:#22c55e,color:#dcfce7,stroke-width:1.5px;
    class A,B,C,G,H step;
    class E warn;
    class F alert;
    class D done;
```

### Authentication, Lock Gate & Initialization

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant Gate as AppLockGate
    participant App as Flutter App / Riverpod
    participant Local as Encrypted Local Store
    participant Cloud as Firebase Auth & Firestore

    User->>App: Launch 1Wallet
    App->>Gate: Check Biometric / PIN Lock
    alt Lock Enabled
        Gate-->>User: Prompt Biometric / PIN
        User->>Gate: Authenticate
    end
    Gate->>Local: Hydrate Cached LedgerState (Instant UI)
    Local-->>User: Show Dashboard / Onboarding
    alt Signed in with Google
        App->>Cloud: Validate Auth Token
        Cloud-->>App: Authenticated Session
        App->>Cloud: Check Remote Snapshot Revision
        opt Remote & Local Differ
            App->>App: Auto-Merge Both Copies (No Data Loss)
            App->>Cloud: Commit Merged Snapshot
        end
    else Offline-Only Mode
        App-->>User: Operate 100% Locally
    end
```

### Always-Merge Cloud Sync Flow

Changes made across Mobile, Web PWA, and MCP assistants automatically merge by record ID so additions are never overwritten.

```mermaid
flowchart LR
    Local["Local Wallet (Phone / Desktop)"] --> Sync{"CloudSyncController"}
    Web["Web Companion PWA"] --> FS[("Firestore GZip Chunks")]
    MCP["MCP Server (AI Clients)"] --> FS
    FS <--> Sync

    Sync -->|"Revision Match"| OK["Up to Date"]
    Sync -->|"Local + Cloud Diverged"| Merge["Auto-Merge by ID (mergeLedgerStates)"]
    Merge --> SaveLocal["Persist Locally"]
    Merge --> PushCloud["Upload Merged Snapshot"]

    classDef client fill:#1e3a5f,stroke:#38bdf8,color:#f0f9ff,stroke-width:1.5px;
    classDef engine fill:#312e81,stroke:#818cf8,color:#eef2ff,stroke-width:1.5px;
    classDef ok fill:#064e3b,stroke:#34d399,color:#ecfdf5,stroke-width:1.5px;
    class Local,Web,MCP client;
    class Sync,Merge engine;
    class FS,OK,SaveLocal,PushCloud ok;
```

### AI Assistant & MCP Server Flow

1Wallet exposes a token-authenticated, rate-limited (`120 req/min`) **Model Context Protocol (MCP)** server so external AI assistants can query your full category hierarchy, accounts, and ledger, and create or update records with full parity to app validation rules. Sensitive on-device `encryptedDetails` are always redacted and never writable via MCP.

```mermaid
sequenceDiagram
    autonumber
    actor AI as External AI Client
    participant MCP as MCP Host / Functions
    participant Auth as SHA-256 Token Guard & Rate Limiter
    participant FS as Firestore (users/{uid})

    AI->>MCP: Tool Call + Bearer Token
    MCP->>Auth: Constant-Time Verify & 120 req/min Check
    alt Unauthorized or Rate Limited
        Auth-->>AI: 401 / 429 Error
    else Allowed
        MCP->>FS: Read GZip Wallet Snapshot
        MCP->>MCP: Validate Schema, Category ID & Cross-Currency FX
        MCP->>FS: Write Updated Snapshot (Preserves encryptedDetails)
        MCP-->>AI: Structured Result
    end
```

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/aqua.png" width="100%" alt="aqua divider">

## 🔐 Security & Privacy Architecture

We take your financial data seriously. Extremely seriously.

- 🛡️ **Biometric & PIN Gate**: `AppLockGate` wraps the entire navigation tree via `local_auth` so no data renders before unlock.
- 🔑 **AES-256-GCM Local Encryption**: Sensitive account details (`encryptedDetails`) and local backups are encrypted with AES-256-GCM / PBKDF2 and never exposed to MCP clients.
- ☁️ **Hardened Firestore Security Rules**: Owner-scoped read/write rules, HTTPS-only update URL validation, and emulator-verified automated rules tests (`firebase/rules.test.mjs`).
- 🤖 **MCP Token Security**: 256-bit random tokens with constant-time hash verification and per-token sliding-window rate limiting (`120 req/min`).
- 📱 **Minimal Android Permissions**: `SmsReceiver` is restricted to `android.permission.BROADCAST_SMS`; permissions remain strictly opt-in.

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/aqua.png" width="100%" alt="aqua divider">

## 📦 Tech Stack & Packages

We stand on the shoulders of open-source giants.

| Layer | Technologies | Purpose |
|-------|-------------|---------|
| **Mobile & Desktop** | `flutter_riverpod`, `go_router`, `fl_chart`, `dynamic_color` | State, declarative routing, charts, Material 3 UI |
| **Ingestion & ML** | `google_mlkit_text_recognition`, Android SMS/Notification capture | On-device receipt OCR & automated transaction parsing |
| **Security & Storage** | `local_auth`, `flutter_secure_storage`, `encrypt`, `shared_preferences` | Biometric lock, AES-256-GCM encryption, offline persistence |
| **Cloud & Backend** | `firebase_auth`, `cloud_firestore`, Firebase Functions | Auth, GZip chunked sync, serverless backend |
| **Web Companion** | React 19, TypeScript, Vite, Tailwind CSS (`pwa/`) | Installable cross-platform web client |
| **AI Integration** | Node/TypeScript MCP Server (`mcp-host/`) | Token-guarded AI ledger access & validation |

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/aqua.png" width="100%" alt="aqua divider">

## 🏗️ System Architecture

```mermaid
flowchart TB
    subgraph Clients["📱 Client Applications"]
        Flutter["Flutter App (Android / iOS / Desktop)"]
        PWA["React + Vite Companion PWA (pwa/)"]
        AIClients["AI Assistants (via MCP)"]
    end

    subgraph AppCore["🧠 Flutter Core Architecture"]
        direction LR
        Router["GoRouter & AppLockGate"]
        UI["Feature Modules + Design Tokens"]
        State["Riverpod + Immutable LedgerState"]
        Ingestion["OCR · SMS · Notifications"]
    end

    subgraph SyncLayer["🔄 Offline-First Data & Security"]
        direction LR
        Crypto["AES-256-GCM KeyStore"]
        LocalStore["Local Encrypted Cache"]
        SyncEngine["CloudSyncController (Always-Merge)"]
    end

    subgraph Backend["☁️ Firebase & MCP Backend"]
        direction LR
        Auth["Firebase Auth"]
        Firestore[("Cloud Firestore\nGZip Snapshot Chunks")]
        MCPHost["MCP Server & Functions\n(120 req/min Rate Limit)"]
        Rules["Firestore Security Rules"]
    end

    Flutter --> Router --> UI --> State
    Ingestion --> State
    State <--> LocalStore
    LocalStore <--> Crypto
    State <--> SyncEngine
    SyncEngine <--> Auth
    SyncEngine <--> Firestore
    PWA <--> Auth
    PWA <--> Firestore
    AIClients <--> MCPHost <--> Firestore
    Rules -.-> Firestore

    classDef client fill:#0f172a,stroke:#38bdf8,color:#f8fafc,stroke-width:1.5px;
    classDef core fill:#172554,stroke:#60a5fa,color:#eff6ff,stroke-width:1.5px;
    classDef sync fill:#1e1b4b,stroke:#a78bfa,color:#f5f3ff,stroke-width:1.5px;
    classDef backend fill:#064e3b,stroke:#34d399,color:#ecfdf5,stroke-width:1.5px;
    class Flutter,PWA,AIClients client;
    class Router,UI,State,Ingestion core;
    class Crypto,LocalStore,SyncEngine sync;
    class Auth,Firestore,MCPHost,Rules backend;
```

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/aqua.png" width="100%" alt="aqua divider">

## 📁 Project Directory Structure (Core)

```text
1wallet/
├── lib/
│   ├── main.dart              # App entry point
│   └── src/
│       ├── app/               # Bootstrap, root widget, prototype sample data
│       ├── auth/              # Authentication controller & session state
│       ├── capture/           # SMS & notification parsing pipeline
│       ├── cloud_sync/        # Always-merge sync engine & write guards
│       ├── data/              # Ledger models, codecs, Riverpod providers
│       ├── design/            # Design tokens, typography, glass styling
│       ├── features/          # Feature modules (home, accounts, budgets, guides, etc.)
│       ├── ledger/            # Derived selectors, balances, net worth math
│       ├── offline_mode/      # Offline-only mode & Google upgrade flow
│       ├── routing/           # GoRouter declarative routes & guards
│       ├── security/          # Biometric / PIN AppLockGate
│       ├── theme/             # Material 3, AMOLED & Light theme engines
│       ├── utils/             # AES-256 key store, currency math, formatting
│       └── widgets/           # Reusable UI components & dialogs
├── pwa/                       # Active web companion PWA (React + Vite + TS)
├── mcp-host/                  # Hosted Model Context Protocol (MCP) server
├── firebase/                  # Firestore rules, emulator tests & Cloud Functions
├── android/ & ios/            # Native platform runners & signing configs
├── web/prototype/             # Screen Studio for multi-width visual testing
├── scripts/                   # Release notes, build & prototype scripts
└── test/                      # Unit, widget, BDD & UI guard test suite
```

### 🌐 Web client: the PWA at `pwa/`

The **active web client** deployed to the Firebase Hosting root
(`https://wallet-1a5af.web.app` / your configured custom domain) is the React
+ TypeScript + Vite Progressive Web App in [`pwa/`](pwa/README.md) — not the
legacy `flutter build web` output. It's a real, installable PWA that reads and
writes the exact same Firestore-backed wallet data as the mobile/desktop app
(same GZip JSON snapshot format at `users/{uid}/wallet_backups/chunk_N`), with
an app-shell-only service worker (auth/wallet traffic is never cached). See
[`pwa/README.md`](pwa/README.md) for architecture details and
[`firebase/README.md`](firebase/README.md) for the Firestore rules test suite.

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/aqua.png" width="100%" alt="aqua divider">

## 📊 Project Statistics

<div align="center">
  <img src="https://github-readme-stats.vercel.app/api/pin/?username=joelpjoji-mns&repo=1wallet&theme=tokyonight" alt="Repo Stats" />
  <br/><br/>
  <img src="https://github-readme-activity-graph.vercel.app/graph?username=joelpjoji-mns&theme=tokyo-night&hide_border=true" alt="Activity Graph" width="80%">
</div>

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/rainbow.png" width="100%" alt="rainbow divider">

## 💬 What People Are Saying (Probably)

> ⭐⭐⭐⭐⭐ *"1Wallet made me realize I spend 40% of my income on avocado toast. I'm broke, but the app is so pretty I don't even mind."* - **Anonymous Millennial**

> ⭐⭐⭐⭐⭐ *"The real-time sync is so fast, my wife saw I bought a PS5 before I even left the store."* - **Soon-to-be Divorced Gamer**

<img src="https://raw.githubusercontent.com/andreasbm/readme/master/assets/lines/rainbow.png" width="100%" alt="rainbow divider">

## ☕ Support & Contributions

We don't accept pull requests that use standard Material 2 colors. If it's not beautiful, it's not merging! 

<div align="center">
  <a href="#"><img src="https://img.shields.io/badge/Buy%20Me%20A%20Coffee-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black" alt="Buy Me A Coffee"></a>
  <a href="#"><img src="https://img.shields.io/badge/Patreon-F96854?style=for-the-badge&logo=patreon&logoColor=white" alt="Patreon"></a>
</div>

<br/>

<div align="center">
  <h3>Built with ❤️ for a better financial future.</h3>
  <br/>
  <!-- Visitors Badge -->
  <img src="https://komarev.com/ghpvc/?username=joelpjoji-mns-1wallet&label=Profile+Views&color=0e75b6&style=flat" alt="visitor badge" />
  <br/><br/>
  <img src="https://capsule-render.vercel.app/api?type=waving&color=315DA8&height=120&section=footer&text=Don't%20Forget%20to%20Star!&fontColor=ffffff&fontSize=20" alt="Waving footer">
</div>

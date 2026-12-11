# Changelog

All notable changes to **1Wallet** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [1.1.0](https://github.com/joelpjoji-mns/1wallet/compare/one_wallet_flutter-v1.0.12...one_wallet_flutter-v1.1.0) (2026-12-11)


### Features

* **accounts:** preserve historical transactions on account deletion and block deletion on active plans ([e5a62b4](https://github.com/joelpjoji-mns/1wallet/commit/e5a62b42d4f7d262d4a70c560c8445110acee07d))
* add automatic update notification snackbar on app startup ([a22770e](https://github.com/joelpjoji-mns/1wallet/commit/a22770e7f98fd0a4e51a14cfa8f13271ec110d79))
* add Charges and Fines to default category taxonomy ([7a5767a](https://github.com/joelpjoji-mns/1wallet/commit/7a5767ac04037e30efda58730f4c03e369743e61))
* add DataBackupScreen for managing ledger snapshots with manual export and auto-backup restore functionality ([ddeea2c](https://github.com/joelpjoji-mns/1wallet/commit/ddeea2cb621b3fab88b4f5c08ef4c0ebb0c76adf))
* add design tokens, app kit widgets, and bottom navigation ([c49ade2](https://github.com/joelpjoji-mns/1wallet/commit/c49ade2f162a6b3dc9c0976abc3f49acb33542b3))
* add interactive trigger/ignore keyword diagnosis and quick actions to test SMS tool ([932a18c](https://github.com/joelpjoji-mns/1wallet/commit/932a18cacf5be1f0c950c75dca06d28f6ff8ac7d))
* add multi-transaction merge in history and SMS duplicate inspection ([3b6e62f](https://github.com/joelpjoji-mns/1wallet/commit/3b6e62f4ccc283c0a9bbca7cc5353accfa61f144))
* add notification listener capture, fuzzy transaction deduplication, optimized notes autocomplete, and iOS PWA enhancements ([7baf17e](https://github.com/joelpjoji-mns/1wallet/commit/7baf17eb06accfc198a0a56a1436b394fe39bc4c))
* add payoff delay buffer for loan forecasting ([14a4127](https://github.com/joelpjoji-mns/1wallet/commit/14a412705982afb0a7bf808a82859f3d52e83e47))
* Add programmatic reload button for web updates ([b14547a](https://github.com/joelpjoji-mns/1wallet/commit/b14547a876df31a68cfb97941a2ae403972ebdf5))
* add recurrence limits and end dates to scheduled transactions ([03f373f](https://github.com/joelpjoji-mns/1wallet/commit/03f373fc8bf606ebfc192bf3741237945828ccdd))
* add status filter to transactions page ([6aae1b4](https://github.com/joelpjoji-mns/1wallet/commit/6aae1b4903839cc594c3e2876d7c299c5a5d4488))
* add thousands separators to number input fields ([2b6276b](https://github.com/joelpjoji-mns/1wallet/commit/2b6276beb998685f5a61541b32b5aa9c2306d590))
* add transactions screen and update project README documentation ([d40d58f](https://github.com/joelpjoji-mns/1wallet/commit/d40d58fd8f49b9dc278931f3e62c5bc9bc429893))
* Add web-specific update handling and hard-refresh instructions ([830e46e](https://github.com/joelpjoji-mns/1wallet/commit/830e46eca127a56d84d847eb0d18c80a3540d5d4))
* **android:** add native home screen app widgets and sync service ([e9c482b](https://github.com/joelpjoji-mns/1wallet/commit/e9c482b697dd58796000a5ac7890e93b689761b4))
* animate home net balance number and add multi-currency cash opening balances ([003fee2](https://github.com/joelpjoji-mns/1wallet/commit/003fee2cb1ca1a96fb553a6bb47adbd2b5c74cd5))
* **architecture:** add Melos monorepo config, one_wallet_money package, a11y tests, i18n scaffolding, DevEx tooling, and handbook ([75a0097](https://github.com/joelpjoji-mns/1wallet/commit/75a00974edd5737b9856ce3d592c4114cbb5d4b4))
* auto-merge safe dependabot PRs ([8c6d8a1](https://github.com/joelpjoji-mns/1wallet/commit/8c6d8a11f62dd88962f25402a5cd6dba650acee3))
* **backup,review,diagnostics:** documents auto-backup path, unencrypted export, review queue ui symmetry, quick capture icons, and diagnostics retention auto-cleanup ([b64a446](https://github.com/joelpjoji-mns/1wallet/commit/b64a44623d663aa462dbe7863b0ae0796163604b))
* balance trend future projection, fix duplicate SMS captures, hide skipped in history, fix plan amount updates ([ce7f350](https://github.com/joelpjoji-mns/1wallet/commit/ce7f350520149b563040b8bf04f8d501ea5a0c69))
* **bdd:** implement executable specs, testing pyramid in test/AGENTS.md, and Step 0 maturity roadmap ([ee0f9ee](https://github.com/joelpjoji-mns/1wallet/commit/ee0f9eea69707f9f6a512331d4d4b8954dc9a490))
* **capture:** replace settings icon with capture diagnostics on review queue and delete capture settings screen ([f15c72a](https://github.com/joelpjoji-mns/1wallet/commit/f15c72a60a5433d24ef85ae7b23957185a897b43))
* **capture:** rescan SMS and notifications on Review pull-to-refresh (v1.0.21+21) ([d0bfb22](https://github.com/joelpjoji-mns/1wallet/commit/d0bfb22cf88eab757b5ada038748fd64f93dbfd9))
* **capture:** support bill statement parsing, card account matching, and transparent notification icons ([7d1895f](https://github.com/joelpjoji-mns/1wallet/commit/7d1895feddd8ee136ec37adf8b7c8608d188ff86))
* **categories:** expand taxonomy with global recurring subcategories and auto-migration v18 ([fc271ac](https://github.com/joelpjoji-mns/1wallet/commit/fc271acef9bab5af88baf5fc6ec3bed6499bbd3a))
* complete glass rewrite of the history page and transaction rows ([ff2932b](https://github.com/joelpjoji-mns/1wallet/commit/ff2932b3ad095a146bc18d85810512cd73838d3c))
* complete iOS liquid glass redesign and UI fixes ([8ff04ba](https://github.com/joelpjoji-mns/1wallet/commit/8ff04bad53c0b871c3d92d0cd62206fac57872d2))
* consolidate auto-capture settings into a single screen ([771121b](https://github.com/joelpjoji-mns/1wallet/commit/771121bca94bf2af937f3c5d9fd1cb9d424eb419))
* custom auto-installing Play update sheet, once-a-day check; v1.0.22 ([1a97d69](https://github.com/joelpjoji-mns/1wallet/commit/1a97d697cf64d6214f49b0e7bd2a6334ee144842))
* deploy unified Flutter Web UI to wallet-1a5af.web.app ([#38](https://github.com/joelpjoji-mns/1wallet/issues/38)) ([443a16e](https://github.com/joelpjoji-mns/1wallet/commit/443a16ece5a93e6996490784a6142ab0091bad11))
* dynamic dashboard widgets, finance fixes, and responsive UI ([9949311](https://github.com/joelpjoji-mns/1wallet/commit/9949311bc39d0336b84c88ac08b841ae145fc825))
* enable edge swipe to open drawer on top-level drawer routes ([93b0c2a](https://github.com/joelpjoji-mns/1wallet/commit/93b0c2abb29b66a7e5c6e0ef84c1403b6a610db5))
* enhance credit card bill and due date notifications with review inbox actions ([0166018](https://github.com/joelpjoji-mns/1wallet/commit/01660189c90f3893b11c1525cef8c3ca09c1fc39))
* Enhance desktop UI with constrained widths, floating container layout, and custom padding ([e80bb37](https://github.com/joelpjoji-mns/1wallet/commit/e80bb376c1a1b24b7d44eda452b027b308479e61))
* enhance iOS compatibility, Darwin notifications, and platform-specific capture handling ([d455d61](https://github.com/joelpjoji-mns/1wallet/commit/d455d619e398d10e0f51f03eb9aefe0c43c5fbb5))
* enhance loans screen to match planned payments layout and actions ([88dcae3](https://github.com/joelpjoji-mns/1wallet/commit/88dcae3c90eb112d3f0ac8aed1c6557ac5f137fc))
* glass dropdown menus, animated island & FAB, AMOLED card outline, glass configuration settings & lag fixes ([7d200d7](https://github.com/joelpjoji-mns/1wallet/commit/7d200d7151b0fc0b9391595be6e18bec574904da))
* glass ripple on account tile select/unselect — whisper-level effect, full tile brightness restored ([07c772c](https://github.com/joelpjoji-mns/1wallet/commit/07c772cfba95d0b5ee7b351544b49e333cb91707))
* **glass:** add interactive optics sliders with real-time preview and fix theme switching reactivity in island bar ([ba5ee62](https://github.com/joelpjoji-mns/1wallet/commit/ba5ee627433141c50744b74599cb7727c3bdfd81))
* header scroll gradient, card urgency stripe, state persistence, categories drill-down, and credit card due dates ([d4f8555](https://github.com/joelpjoji-mns/1wallet/commit/d4f8555cce3368a795f677b88c2a96d1704d347e))
* **home:** add payday, card bill and unusual spending widgets (v1.0.18+18) ([da42e6e](https://github.com/joelpjoji-mns/1wallet/commit/da42e6ed3354fc722c4e591d0a42f135998f77bf))
* **home:** display hover/touch date on balance trend x-axis and prevent date overlaps ([ca30ddf](https://github.com/joelpjoji-mns/1wallet/commit/ca30ddf25ef95910cf38593c8d1239990f3eb125))
* **home:** enable internal scrolling for RecentRecordsHomeWidget within 5-item fixed height ([0a6699a](https://github.com/joelpjoji-mns/1wallet/commit/0a6699a007e9d3d0ee471f4ed1873b358c58ea32))
* **home:** filter balance trend widget by selected account from all accounts ([caa9c79](https://github.com/joelpjoji-mns/1wallet/commit/caa9c796fa7d71dd023f56d2334d51e38e2e5162))
* **home:** reorder default dashboard widgets; drop dead reviewQueue entry ([b81772c](https://github.com/joelpjoji-mns/1wallet/commit/b81772c064e4dc88bf69aeda6be4030655cd9012))
* **home:** widget taps open History with matching filters (v1.0.30) ([1133310](https://github.com/joelpjoji-mns/1wallet/commit/1133310d1860604d1e6756599181707db3dc28a7))
* implement AccountEditorScreen for managing account details, visibility, and secure information ([5db2454](https://github.com/joelpjoji-mns/1wallet/commit/5db2454d13c2a97efb8b920159d59f1cb09aeedc))
* implement cloud sync functionality and refactor sync logic ([a915232](https://github.com/joelpjoji-mns/1wallet/commit/a9152329574d05bf4470986a459c7a14f9b1009a))
* implement comprehensive feature screens, widgets, ledger logic, and tests ([e5480ab](https://github.com/joelpjoji-mns/1wallet/commit/e5480abae2e3c9331f90a1b3b853659436e954dd))
* implement dynamic debt payoff simulator and enhanced forecast UI ([a26e3d1](https://github.com/joelpjoji-mns/1wallet/commit/a26e3d1fa80b0976783f0a1198df7980eb281f0f))
* implement ledger state serialization, deserialization, and version migration logic ([3f6b7f9](https://github.com/joelpjoji-mns/1wallet/commit/3f6b7f977671ff06794c3675e4e9d76d1e604eb3))
* implement notification and SMS capture features with associated routing and platform-specific logic ([2a69068](https://github.com/joelpjoji-mns/1wallet/commit/2a690682c8365faaf50c0987478fc7326f697132))
* implement transaction management, cloud sync guards, and PWA ledger support ([baefa92](https://github.com/joelpjoji-mns/1wallet/commit/baefa92d05c337e1df3a8c3c4b70550e45538ccb))
* **imports:** add comprehensive Indian bank PDF tests and support Value Date & opening balance delta ([f01894e](https://github.com/joelpjoji-mns/1wallet/commit/f01894ec67588844419efe08cc7c79f4edd4444a))
* **imports:** universal bank-agnostic statement parser with self-recovery and password support ([6a1b840](https://github.com/joelpjoji-mns/1wallet/commit/6a1b8405ac9d5260a30a56743a122d89148d7bfa))
* **imports:** wire up bank statement PDF import route and navigation ([3001afc](https://github.com/joelpjoji-mns/1wallet/commit/3001afc1fea764a2f65eff27f89c9206c91b5242))
* improve Liquid Glass UI, sync safety, and performance ([4b2ecd6](https://github.com/joelpjoji-mns/1wallet/commit/4b2ecd63f0b4471db7657d7a08257cc255a08bc5))
* integrate Dart parity and balance calculation into MCP server and mobile app updates ([27cea8b](https://github.com/joelpjoji-mns/1wallet/commit/27cea8b70ea6a20a08a52a5fdfd0bef81d0402dd))
* interactive forecast graph with zoom, tooltips, and milestones ([b2edf5e](https://github.com/joelpjoji-mns/1wallet/commit/b2edf5ee9dc5301a6ffc95f0317c6c2449e0f6d2))
* **loans,mcp:** fix loan account lifecycle, add per-user MCP server/API & Settings token manager (1.0.44+44) ([0e4f170](https://github.com/joelpjoji-mns/1wallet/commit/0e4f170deed753b3552192b53badc82047a6b01e))
* **loans:** enhance intelligent loan forecasting engine and ui ([39130cf](https://github.com/joelpjoji-mns/1wallet/commit/39130cfabdcb5343a7ba2fe10fe92e7fc0fbf1c9))
* **loans:** interactive zoomable forecast chart, segmented allocation, EMI fix ([776dff2](https://github.com/joelpjoji-mns/1wallet/commit/776dff242edb4f512a4b3d811e2e3bb41f6c26ae))
* locale-aware number formatting in all text inputs ([39aad34](https://github.com/joelpjoji-mns/1wallet/commit/39aad340a352c351d8640f85a8daf9ec908e3278))
* **mcp:** add Spark-compatible Vercel and local stdio/HTTP MCP host ([dec97a9](https://github.com/joelpjoji-mns/1wallet/commit/dec97a921e1bf40dfa40ba9bc9b3d0359cc09212))
* Merge Imports UI into Sync Screen and fix auto upload logic ([a77a5db](https://github.com/joelpjoji-mns/1wallet/commit/a77a5dbf9f052d963187df4916a5514a5713bb19))
* migrate stats widgets to home and rebuild planner with 15 planning widgets ([6938602](https://github.com/joelpjoji-mns/1wallet/commit/6938602c7b92889b6a2fde1fe5582d48441515f6))
* net tag breakdown, larger home dropdowns, planned card spacing & loan paid fix; v1.0.24 ([19f8739](https://github.com/joelpjoji-mns/1wallet/commit/19f87398faca6664fad8ffc0813b23ea147b15c5))
* **observability:** add structured logging with PII redaction, crash reporter, perf tracer, and privacy analytics ([411f090](https://github.com/joelpjoji-mns/1wallet/commit/411f090b3677ce13dddae816ba8c7a59f4de7900))
* **offline:** add offline-only local wallet mode with Google upgrade path ([d550740](https://github.com/joelpjoji-mns/1wallet/commit/d5507405b5390d8ab89b3141181fe215011e24c4))
* **onboarding:** add compact workflow tours (v1.0.16+16) ([e14236f](https://github.com/joelpjoji-mns/1wallet/commit/e14236f7fefd1f2452710e97e2c3ce6fa676b547))
* **onboarding:** rewrite app tour into unified interactive story (v1.0.17+17) ([59d1829](https://github.com/joelpjoji-mns/1wallet/commit/59d1829d0adb30bb8b62e2c84d3b25c3574de3ef))
* overhaul widgets manager screen into live gallery ([e7ddc91](https://github.com/joelpjoji-mns/1wallet/commit/e7ddc915d0cfe00bf5324f949cf67bd285c39340))
* per-digit privacy masking everywhere + quick privacy toggle and settings revamp ([409bb89](https://github.com/joelpjoji-mns/1wallet/commit/409bb89c6f8f8d9c8804d50bc35dc4fea9e51255))
* polish live progress bars, resizable widget scaling, and high-res thumbnails ([6e9cfe1](https://github.com/joelpjoji-mns/1wallet/commit/6e9cfe16994b955cd99370aecb227a9c07b6d444))
* redesign desktop layout natively in Flutter ([47e6818](https://github.com/joelpjoji-mns/1wallet/commit/47e6818846f16c54767b8af7829468d113cc4607))
* Redesign desktop layout to fill screen and use multi-column dashboard ([269d18d](https://github.com/joelpjoji-mns/1wallet/commit/269d18d4eae1a8403dc010716a86334f6fed0404))
* **release:** align version numbering schema to 21xxxxx base with 2-digit patch padding ([364d13b](https://github.com/joelpjoji-mns/1wallet/commit/364d13bcff1e333a79eda01339dabfa4ca064743))
* **release:** configure Fastlane for Android/iOS, release-please automation, Dependabot, and security scan CI ([f914bed](https://github.com/joelpjoji-mns/1wallet/commit/f914bed184b6962c66467f94ed8e7e79b6241935))
* **release:** implement strict 00..99 patch and 0..9 minor rollover schema with seamless legacy migration ([cb8ed14](https://github.com/joelpjoji-mns/1wallet/commit/cb8ed147f14a0a6ad2af8bd11b9287331fa5d4bf))
* restore deleted accounts, loan lifecycle, one-line headers; v1.0.26 ([b31803d](https://github.com/joelpjoji-mns/1wallet/commit/b31803d2fe0f6b139983420c134aff1719d1ad87))
* robust backup and restore protections with safety heuristics ([4a1f03e](https://github.com/joelpjoji-mns/1wallet/commit/4a1f03e328ddedab1aad195a31d9d49ce6a68c83))
* robust SMS/notification account matching with exhaustive multi-signal scoring ([7eb02ee](https://github.com/joelpjoji-mns/1wallet/commit/7eb02ee17bafe80224f2f34145b14b31184f6606))
* **settings:** add delete account with cloud and local data wipe ([777118f](https://github.com/joelpjoji-mns/1wallet/commit/777118f36cef9ab0161dc69cfd5f465a92d70a20))
* **settings:** add feedback and about screens, surface contrast and outline sliders, calibrated island optics ([b940955](https://github.com/joelpjoji-mns/1wallet/commit/b9409552dd908b865dec3d4de72e8943567d373b))
* **settings:** allow profile display name editing for Google accounts and add clear data in offline mode ([405d1b3](https://github.com/joelpjoji-mns/1wallet/commit/405d1b36084b16ec2883f8b2ad966ec6628798e0))
* Setup multiple github actions workflows ([f19c4d6](https://github.com/joelpjoji-mns/1wallet/commit/f19c4d69b3a7a2f4aa3e30d424441cd757a7e77c))
* SMS parsing overhaul and review queue improvements ([912f00d](https://github.com/joelpjoji-mns/1wallet/commit/912f00d04051ecd2d9b26cfc1d4e9980877ac0e1))
* **sms:** unified trigger/ignore filter, dedicated capture page, richer notification ([aaf0ee8](https://github.com/joelpjoji-mns/1wallet/commit/aaf0ee8e956b26ef217fca4cfc04c89d5edee229))
* **store:** add matching 1024x500 feature graphic without alpha ([b07dda9](https://github.com/joelpjoji-mns/1wallet/commit/b07dda9c1b867a2d9c8b29b38983c19ba16f5af7))
* **store:** add ultra-premium Midnight Obsidian and Warm Silk 1024x500 feature graphics ([b91fbba](https://github.com/joelpjoji-mns/1wallet/commit/b91fbba6ebea5b0d52447f6894a560cf99aa644a))
* **store:** apply Shipshot Market/Greenhouse creative editorial promo cards with crisp art lines and premium serif hierarchy ([4e244ee](https://github.com/joelpjoji-mns/1wallet/commit/4e244eec2173b2e8b8105865b9d4e35bb9908696))
* **store:** bump version to 1.0.7+7, fix workflow signing decode, and add 8 Shipshot-style promo cards ([ae3a2d7](https://github.com/joelpjoji-mns/1wallet/commit/ae3a2d794ed1c7db4d7012b98b4e02e4e84407be))
* **store:** preserve exact 1280x2856 phone screenshot resolution and center pill badges mathematically ([0e7823b](https://github.com/joelpjoji-mns/1wallet/commit/0e7823b90473c8150868d922e4bf2ae9f21c96e3))
* **tags,cards:** inline tags field with immediate saved suggestions, sort credit utilization descending, and retire legacy cards debt tiles ([39f2495](https://github.com/joelpjoji-mns/1wallet/commit/39f24953721403597439856d9307b71fe821ba3a))
* **theme:** calibrate dark surface contrast curve and add dedicated Island Bar & FAB outline controls ([bbc550e](https://github.com/joelpjoji-mns/1wallet/commit/bbc550e37104cd6ff5053676e66dc2cbcb59eb15))
* total credit utilisation summary, redesign account groups & deletion screen; v1.0.23 ([d8c8286](https://github.com/joelpjoji-mns/1wallet/commit/d8c8286e2a8d5ceda2db73709be80b9d65d21177))
* true linear scroll fade mask across all screens and calendar day-of-month picker for card dates ([596d63d](https://github.com/joelpjoji-mns/1wallet/commit/596d63de2846523284ba2b4a052760e87dbc9c27))
* **ui-kit:** add canonical feedback, dialog, sheet, loading and grouped-row helpers [skip release] ([5d5350d](https://github.com/joelpjoji-mns/1wallet/commit/5d5350de5d760e112feb55e0186d3f8538b3d406))
* **ui,transactions:** multi-select category picker, clean tag field, manage navigation, and retire legacy widgets ([d0f0d26](https://github.com/joelpjoji-mns/1wallet/commit/d0f0d261cf88c8d510c621c6f391e93fa22139af))
* **ui:** add glass dropdowns to add-record and transactions, optimize render performance ([f78369b](https://github.com/joelpjoji-mns/1wallet/commit/f78369bdec66f2bc2e618307078315912cbac7ad))
* **ui:** add liquid glass materialize transitions, sheet dismissal, and top bar liquid styling ([72caee5](https://github.com/joelpjoji-mns/1wallet/commit/72caee5c324d713532ca42b119c3e3c72d559bf7))
* **ui:** add modular home dashboard widgets, offline profile avatar, and liquid glass refinements ([61c45ec](https://github.com/joelpjoji-mns/1wallet/commit/61c45ec98e6517170341e4900355b3b1379f577c))
* **ui:** add system-wide liquid glass finish settings with interactive live preview ([3c8ea45](https://github.com/joelpjoji-mns/1wallet/commit/3c8ea45f5b19479cb80ca24c43b7192b3bea9b16))
* **ui:** category tree picker, calendar multi-category filter, full-width loan forecast, drawer backup navigation, and account tab switching ([252e0f7](https://github.com/joelpjoji-mns/1wallet/commit/252e0f729b34b93c32432903bf5d2fabd9b83a43))
* **ui:** compact plan summaries, history filters and large-text fixes (v1.0.15+15) ([7fed9bd](https://github.com/joelpjoji-mns/1wallet/commit/7fed9bd7ad62f8df0017843be6a22447562076a5))
* **ui:** complete iOS liquid glass UI overhaul using g1455 ([c466b42](https://github.com/joelpjoji-mns/1wallet/commit/c466b4219f53cb77f7288ac9a5c79851bfe84974))
* **ui:** history day dividers, accounts scroll/filters, notes autocomplete, planner widgets ([5212720](https://github.com/joelpjoji-mns/1wallet/commit/52127200de810c2c34b6939692f796c744120780))
* **ui:** polish layouts and offline wallet controls ([d07eed3](https://github.com/joelpjoji-mns/1wallet/commit/d07eed3ebb6cb79d16f6253a3a43b3f59fa7872c))
* **ui:** refine clean sleek iOS glass dock, remove harsh rims and polish aesthetics ([aed4b36](https://github.com/joelpjoji-mns/1wallet/commit/aed4b365f819cb2fd0354ae9e6bcc7a244f97959))
* **ui:** refine glass defaults, changelog route, review actions, records animation, and promo cards ([4d1fdc2](https://github.com/joelpjoji-mns/1wallet/commit/4d1fdc216717d1d4850c5b02808b1ab197a0242b))
* **ui:** restore clean sleek iOS glass dock and borderless aesthetics ([24e56e9](https://github.com/joelpjoji-mns/1wallet/commit/24e56e9930d178deab32c123821c10c07c9b31ae))
* **ui:** simplify glass appearance settings and update home widgets ([8682c1c](https://github.com/joelpjoji-mns/1wallet/commit/8682c1c5166d4ea74ade1b7fad47e775d5f57a41))
* **ui:** unify 1Wallet on one consistent design system ([95b96d3](https://github.com/joelpjoji-mns/1wallet/commit/95b96d31af5a25570e1292242a043356276e3f67))
* unlock and enhance responsive desktop UI ([a03d3f4](https://github.com/joelpjoji-mns/1wallet/commit/a03d3f4ceb7ca5bed0a7f075518bc88d4183a1ec))
* **updates:** add Google Play in-app updates and resolve loan-plan-transaction integration (v1.0.14+14) ([f867703](https://github.com/joelpjoji-mns/1wallet/commit/f8677032de09fa1210d55c6af621345ea44d0a49))
* **updates:** categorize release changelogs into mandatory sections and streamline complete older release history via GitHub API ([2c61950](https://github.com/joelpjoji-mns/1wallet/commit/2c619501339a6d2618fa69664bc53ff453c92622))
* **updates:** keep persistent refresh button on top right and install button in screen body ([71ef26a](https://github.com/joelpjoji-mns/1wallet/commit/71ef26a8364bed0f6326654099dc61e65c0c8374))
* **updates:** transition release to 2.2.00 with clean 4-digit build display (2200) and safe Android upgrade code ([6729ae9](https://github.com/joelpjoji-mns/1wallet/commit/6729ae9c66d40c356655dd68fe009e8ad90a753d))
* **widgets:** add premium native home widgets with dynamic theming and high-res previews ([eb7e7da](https://github.com/joelpjoji-mns/1wallet/commit/eb7e7da50cfea6f983adf3ae8b3204d5d5939d34))
* **widgets:** match Flutter cards with responsive native layouts ([b07f302](https://github.com/joelpjoji-mns/1wallet/commit/b07f302368af3b2c4098562379724aaa851f2952))
* **widgets:** render pixel-perfect flutter tiles for native android widgets ([1cfbbdd](https://github.com/joelpjoji-mns/1wallet/commit/1cfbbddf288e26d7b9d9a464b97b156b53ca56f5))
* workflow controls, deleted-account history, archived totals fix (1.0.28) ([6355856](https://github.com/joelpjoji-mns/1wallet/commit/6355856384c25e8bef17973cb5a2c5413db6a2ba))
* Workflows automations, permanent account delete, Play update flow (1.0.27) ([a511ec1](https://github.com/joelpjoji-mns/1wallet/commit/a511ec1b9590865d6225bd52a92988adbefd6e44))


### Bug Fixes

* absorb horizontal drag on charts and increase label constraints ([b9e106a](https://github.com/joelpjoji-mns/1wallet/commit/b9e106aa8a130db2b915969e06de0225c5a0d335))
* add QUERY_ALL_PACKAGES permission for app list ([940ebe0](https://github.com/joelpjoji-mns/1wallet/commit/940ebe0d5ef680769a8702c554122724ddf4a21a))
* align BalanceTrendWidget TODAY balance with chart value and add HitTestBehavior.opaque ([766b672](https://github.com/joelpjoji-mns/1wallet/commit/766b6725314eb4fb5e2a1a3771853906f26d7f29))
* **android:** add missing Drawable import in MainActivity ([559d46e](https://github.com/joelpjoji-mns/1wallet/commit/559d46e0d717e757437e32754c1a97afe9758039))
* **auth,ui:** robust sign out lifecycle, clean changelog view, align notification actions, and date range arrow/swipe navigation ([239f976](https://github.com/joelpjoji-mns/1wallet/commit/239f9764f122b88de98eac5db01c739ba07ef6b4))
* **auth:** integrate google-services plugin, fix Android OAuth clientId resolution, bump to 1.0.0+5 ([8aaf959](https://github.com/joelpjoji-mns/1wallet/commit/8aaf9599a1c722bd95a40e5a2a7bfe40a7e88429))
* **balance-trend:** align x-axis to current date with even intervals and at least 6 dates ([64574e7](https://github.com/joelpjoji-mns/1wallet/commit/64574e75335aecb4a1445e98755301999d48cbbd))
* **build:** guard Android release signing when keystore is empty and fix CI actions ([80346f4](https://github.com/joelpjoji-mns/1wallet/commit/80346f4f8642a565cc627fb7e33def17a69c2ef4))
* **build:** revert AGP to 9.0.1 ([e3c95b6](https://github.com/joelpjoji-mns/1wallet/commit/e3c95b6e1663dceaf3ef7f751b7923ec43e3ad57))
* cache bust web manifest to force pwa update ([ffdc796](https://github.com/joelpjoji-mns/1wallet/commit/ffdc7963e47781fc6a462e9871a64cb77329d01c))
* **calendar:** convert transaction amounts to baseCurrency before summing monthly and daily totals ([1f5210c](https://github.com/joelpjoji-mns/1wallet/commit/1f5210c2645b1acd60588e26ccf3256454ca678d))
* **capture:** align review card actions OCD grid and restore direct app bar icons ([471e430](https://github.com/joelpjoji-mns/1wallet/commit/471e4304440d9d66235fb363d5d4a3a920643109))
* **capture:** center Dismiss button between Block and Confirm in 3-button row ([8d3fda3](https://github.com/joelpjoji-mns/1wallet/commit/8d3fda3a1bba08589185e93ce425cd3bd967bdeb))
* **capture:** deduplicate native notifications, add transfer capture and planned payment matching ([34e07c5](https://github.com/joelpjoji-mns/1wallet/commit/34e07c5e52e1411a25f6206aa775fae19aa77449))
* **capture:** sanitize merchant display fallback and balance review queue actions ([eacf478](https://github.com/joelpjoji-mns/1wallet/commit/eacf47835885097cabcce08da1909724f4aadf27))
* **capture:** shorten block label to 'Block' and align 'Confirm Transfer' to right edge ([5241db3](https://github.com/joelpjoji-mns/1wallet/commit/5241db317e8449d3ed4d0c4f23b9cc095a3a25a9))
* **cards:** include savings in account type picker and support both card/credit_card in CardsScreen ([3e61566](https://github.com/joelpjoji-mns/1wallet/commit/3e6156617e068be637167ddba2a97738e8a45f39))
* **ci:** resolve AGP splits conflict and remove invalid target flag from gh release edit ([0887cc6](https://github.com/joelpjoji-mns/1wallet/commit/0887cc69ff1d14d9fd6033d13aa0755a9b8777a7))
* **ci:** resolve oxlint react warnings and pin ubuntu-24.04 runner ([9486cbd](https://github.com/joelpjoji-mns/1wallet/commit/9486cbd1db10b0c9f6c992b505eaf4fb488a8dae))
* **ci:** robust base64 decoding with printf and ignore-garbage flags ([9419527](https://github.com/joelpjoji-mns/1wallet/commit/94195273f77e2675043cc83c83e0fded9ef2a2f7))
* **ci:** strip utf-8 bom from keystore credentials in gradle and workflow ([6898284](https://github.com/joelpjoji-mns/1wallet/commit/6898284782257501dbb43e9f7fc1dea117e800ef))
* **ci:** touch dummy config.env before flutter analyze in security scan ([661c31a](https://github.com/joelpjoji-mns/1wallet/commit/661c31a9ad207df40e67e8fb474c1fde091b3f03))
* **ci:** upgrade Gradle wrapper to 9.3.1 and add build dependency validation skip for Flutter 3.50+ compatibility ([4632241](https://github.com/joelpjoji-mns/1wallet/commit/4632241b2c344eedbd3719533332ecab35d9329b))
* clean accent logic and early theme mode boot sequence ([51bf530](https://github.com/joelpjoji-mns/1wallet/commit/51bf530c4e15181fb815e622fd87405b7e525af8))
* clear downloaded apk updates from temporary directory to free up cache space ([3d2de3d](https://github.com/joelpjoji-mns/1wallet/commit/3d2de3d2f99ee133e70c5446102792f03615213a))
* closed account in tx picker, auto-archive paid-off loans, planner tile filters, forecast balance display ([4a2fe49](https://github.com/joelpjoji-mns/1wallet/commit/4a2fe49835c609dd50fedc68fa501dd30c33fc8b))
* compact controls and planned payment layouts; v1.0.25 ([372066a](https://github.com/joelpjoji-mns/1wallet/commit/372066a1d2b68694f53ac59f94250493a170b189))
* **compliance:** remove READ_MEDIA permissions, remove open_filex, and bump version to 1.0.0+2 ([56977f9](https://github.com/joelpjoji-mns/1wallet/commit/56977f9a13a75876a6fb566b515f0d8ce536c148))
* compute actual paid progress and sync past loans with plans, add close account option ([d022079](https://github.com/joelpjoji-mns/1wallet/commit/d0220795324d247e290bc433170d69ee237843d3))
* condense settings screen elements and tighten spacing ([d7933f7](https://github.com/joelpjoji-mns/1wallet/commit/d7933f74e77950d61283050ba81d0b1ccc77c2a3))
* correct github token resolution in release pipeline ([277115d](https://github.com/joelpjoji-mns/1wallet/commit/277115def1993a4e9359111fce6f873fbdd75ead))
* correct pipeline commands and syntax ([6ca369a](https://github.com/joelpjoji-mns/1wallet/commit/6ca369a7732554a13bd4707ab2b194a5dcdb9694))
* correctly handle generic loan repayments and report exclusions in liquid cash simulator ([bd56726](https://github.com/joelpjoji-mns/1wallet/commit/bd567268947e33ac27eea0b7a1431121cafc5c3c))
* correctly split past and future deltas to capture today's scheduled plans ([f75f411](https://github.com/joelpjoji-mns/1wallet/commit/f75f4113f22632eb6a9b672231be47ce97cd3061))
* **currency_calculator:** handle comma inputs, adjust text field flex and add auto-shrinking font sizes ([21268a1](https://github.com/joelpjoji-mns/1wallet/commit/21268a1ee3af646536ba54dff6c8acc636a64fd7))
* **deps:** lock google_sign_in and dynamic_color to stable versions preventing compile errors ([2daf79d](https://github.com/joelpjoji-mns/1wallet/commit/2daf79d36e97055bdc5502fabecccb67aceab9e7))
* Disable Firebase CDN caching for PWA service worker and index.html to force immediate updates ([17f91ab](https://github.com/joelpjoji-mns/1wallet/commit/17f91ab1cc90e644ceab040d4f8f48a591c23425))
* dynamically calculate x-axis interval and bar width for zoomable forecast charts ([4ccb05f](https://github.com/joelpjoji-mns/1wallet/commit/4ccb05ff10fc58e916f72f4271022e844b3de1d6))
* enforce explicitly dark transparent glass default for app island & home avatar circle ([67c1245](https://github.com/joelpjoji-mns/1wallet/commit/67c1245878f642e5bf872b879d1715380e3b134e))
* **firebase:** purge extra fields using updateMask and deploy firestore rules during release ([2084698](https://github.com/joelpjoji-mns/1wallet/commit/208469840c1cf7a7057b626cfcbb30e3370fde95))
* graph display bugs and bounds logic ([20edff4](https://github.com/joelpjoji-mns/1wallet/commit/20edff4d487d32a44628f6fd87c655f49bc927f2))
* hard delete actually deletes — Delete forever purges account, transactions and planned-payment templates (1.0.42) ([dc57bd4](https://github.com/joelpjoji-mns/1wallet/commit/dc57bd42332d998a958a01b600bd6d0233512703))
* hard delete actually deletes — Delete forever purges account, transactions and planned-payment templates (1.0.42) ([29c9cb5](https://github.com/joelpjoji-mns/1wallet/commit/29c9cb5b66d319f8a8ef7e9d403a50c927e39b66))
* hard delete actually deletes — Delete forever purges account, transactions and planned-payment templates (1.0.42) ([daf1be2](https://github.com/joelpjoji-mns/1wallet/commit/daf1be24a259b800a2ae3335338dc54e37ab94ec))
* hard delete actually deletes — Delete forever purges account, transactions and planned-payment templates (1.0.42) ([8afb977](https://github.com/joelpjoji-mns/1wallet/commit/8afb9773ac20757706b275bb7aa1e051389b3996))
* hard delete actually deletes — Delete forever purges account, transactions and planned-payment templates (1.0.42) ([c2a93f3](https://github.com/joelpjoji-mns/1wallet/commit/c2a93f3513deeb3f8db1eeeed12f0909e69b2e32))
* hard delete actually deletes — Delete forever purges account, transactions and planned-payment templates (1.0.42) ([3047bcb](https://github.com/joelpjoji-mns/1wallet/commit/3047bcb0d5d933833db1b2fda2e81ad9ff86f49e))
* hard delete actually deletes — Delete forever purges account, transactions and planned-payment templates (1.0.42) ([a1fc761](https://github.com/joelpjoji-mns/1wallet/commit/a1fc7617ded32d0e658a2aa1d48484687634f397))
* harden wallet state and recovery flows [skip release] ([9b7679c](https://github.com/joelpjoji-mns/1wallet/commit/9b7679cf114e4ded880479797630ab8aa17aecd2))
* history shows all transactions by default; recent records uses this-week filter with focused options ([ebb0fa1](https://github.com/joelpjoji-mns/1wallet/commit/ebb0fa126330c94c7fd772daa4af48a6b85d530f))
* **home:** convert scheduled loan EMI amounts to displayCurrency dynamically in LoanEmiHomeWidget ([47d5671](https://github.com/joelpjoji-mns/1wallet/commit/47d5671b4dbeca451c3d2c396a2367297c5343f2))
* **home:** ensure widget timeframe filters accurately reflect data and prune inapplicable filters ([2f9e6a1](https://github.com/joelpjoji-mns/1wallet/commit/2f9e6a159021d08730fa9b6716f78d0486bfc565))
* **home:** order the Widgets Gallery by Home order then default order, not raw enum order ([99f3b68](https://github.com/joelpjoji-mns/1wallet/commit/99f3b6870138e5b6eee23af3e02af23c5747e1db))
* **home:** preserve balance animation across currency switches ([cb09e05](https://github.com/joelpjoji-mns/1wallet/commit/cb09e0513e6d5b106975bd3d0b70e3d9a2da66bf))
* **home:** restore currency switcher dropdown in balance dashboard tile ([11ce8b3](https://github.com/joelpjoji-mns/1wallet/commit/11ce8b3af8f613bfe1ca8b22ac8f0b2d184860fa))
* **home:** show active account filter subtitle and contextual empty-state in recent records ([4d1bccd](https://github.com/joelpjoji-mns/1wallet/commit/4d1bccda9d4458d7624ca05c6a23f4c2a82dd5e3))
* **icons:** fix missing search icons and add currency-specific icons across pickers and setup (v1.0.13+13) ([2213717](https://github.com/joelpjoji-mns/1wallet/commit/2213717fae2684dc7ff101ff6482955f329ff921))
* include credit cards and non-loan liabilities in the simulator to mirror calendar net exactly ([d7bdb92](https://github.com/joelpjoji-mns/1wallet/commit/d7bdb92571aff2a9a00966a92b5bfe8a9d75d7bd))
* include future one-off scheduled transactions in loan forecast simulation ([cfd1471](https://github.com/joelpjoji-mns/1wallet/commit/cfd1471ffb812f3459bd59833f3fb316bd0d3be7))
* **loans:** fix multi-currency conversion in overview EMI sum and ensure principal fallback in effectiveLoanDetails ([b73f81f](https://github.com/joelpjoji-mns/1wallet/commit/b73f81fb84e67019e5814b651bdc80d4cb3effd0))
* **loans:** normalize non-monthly loan EMIs to true monthly rate for projections ([a62421d](https://github.com/joelpjoji-mns/1wallet/commit/a62421d4b939f3abbed48f3f422341b8f23a929c))
* make addPostFrameCallback async for secure keystore ([170534a](https://github.com/joelpjoji-mns/1wallet/commit/170534a779e401c2c6d2ebb9ee41bce6e2fecbe4))
* **mcp-host,hosting:** add vercel outputDirectory public page and allow vercel.app in Hosting CSP ([ac65133](https://github.com/joelpjoji-mns/1wallet/commit/ac6513370e64828e8ac64ae94d2f1adfb8ecd387))
* **mcp-host:** pin firebase-admin v13 and Node 22 LTS for Vercel runtime ([484d2c8](https://github.com/joelpjoji-mns/1wallet/commit/484d2c801d912cb900202782036d18d9bfe60539))
* **navigation:** prevent back button from resetting to home, prioritize back action on pushed routes, and add back button to category picker ([507eb31](https://github.com/joelpjoji-mns/1wallet/commit/507eb317e28c37c6ff308ac074ec48a0e541e365))
* notification capture not appearing in review queue ([6187680](https://github.com/joelpjoji-mns/1wallet/commit/6187680a765f5bdd232a7cdf0e6b68c7efab420b))
* **onboarding:** stop repeated tour cloud sync warnings (v1.0.20+20) ([cd1af3b](https://github.com/joelpjoji-mns/1wallet/commit/cd1af3b36d1f30728010fd972754f2d937d5fd49))
* pipeline secrets handling ([46b3526](https://github.com/joelpjoji-mns/1wallet/commit/46b352609f85a894683787b9929fc025a47d0803))
* **planner:** add missing /budgets and /accounts routes and create BudgetsScreen ([ace6657](https://github.com/joelpjoji-mns/1wallet/commit/ace66579cec0e12cafaf5cb6f8462a58f762ee48))
* **planner:** fix financial formula and logic bugs across planner widgets ([cd74e11](https://github.com/joelpjoji-mns/1wallet/commit/cd74e1138abe9d1c5b46c9a23ca5f58534963c74))
* prevent layout exception during screen rotation on bottom nav bar ([d730f25](https://github.com/joelpjoji-mns/1wallet/commit/d730f25213a2ef36feec6bca77e2cf09967e441d))
* prevent loan edit form from overwriting account flags (showOnHome, includeInTotals, etc.) ([28f933d](https://github.com/joelpjoji-mns/1wallet/commit/28f933da80a048d2b18235a0861fa0966d131e81))
* propagate clearOriginalAmount in add_record, recurring, and loan form screens ([e178072](https://github.com/joelpjoji-mns/1wallet/commit/e178072b634425f51449d10cc0e599a24ec4342a))
* **quality:** clean up unused variables, dead imports, and async build context guards across features ([17e1a74](https://github.com/joelpjoji-mns/1wallet/commit/17e1a74ef950b05560e13a73628d58a62e7956c2))
* refactor balance trend selectors to generate daily points to fix chart time scale ([d0d1a3f](https://github.com/joelpjoji-mns/1wallet/commit/d0d1a3f152d7fe1d45c58eaedee1e8fedd07cc12))
* remove account tile glass ripple overlay and fix island bar background freeze during page swiping ([94e5594](https://github.com/joelpjoji-mns/1wallet/commit/94e5594076a0ffd2283c7058dd70d154225e5412))
* Remove floating device styling from desktop layout ([e6a3c35](https://github.com/joelpjoji-mns/1wallet/commit/e6a3c35075f9c33c8cd3511ba217b5c19b4a482c))
* remove invalid github action syntax ([e69a9f7](https://github.com/joelpjoji-mns/1wallet/commit/e69a9f78b06807a9a97dcd360a47017372be8efc))
* remove invalid parameter in upsertAccount ([9e5298e](https://github.com/joelpjoji-mns/1wallet/commit/9e5298e11cc0842500e119ab7cf1b6c76e653623))
* remove remaining tinting overrides from app theme ([921fc7e](https://github.com/joelpjoji-mns/1wallet/commit/921fc7e65e9206050b753888f1e394ef371ce797))
* remove unused _merchantRuleKey function ([d1fef47](https://github.com/joelpjoji-mns/1wallet/commit/d1fef47dcd20c1839aaf02dfb8b28c7de50eaae9))
* rename remaining liquidDeltas usage to futureDeltas ([e9c4186](https://github.com/joelpjoji-mns/1wallet/commit/e9c418605558b9a2d99cad8de6b2bb4d7587f82f))
* **reports:** clean up balance breakdown loop in home_dashboard_selectors ([adc0ecf](https://github.com/joelpjoji-mns/1wallet/commit/adc0ecf811128a2f7724ee9d5b20649149a67072))
* Resolve build errors and scope issues in sync controller ([a9ed209](https://github.com/joelpjoji-mns/1wallet/commit/a9ed20993b1b7abdbb06f61787ae7f2b916c13ad))
* resolve calendar island FAB collision, wire dynamic glass settings to island & FAB, and revert AMOLED card shadow ([fc53a23](https://github.com/joelpjoji-mns/1wallet/commit/fc53a23edcec1e50fe45c903f102a98489b6bca8))
* resolve cloud sync conflicts and unify themes ([5349dd9](https://github.com/joelpjoji-mns/1wallet/commit/5349dd9f655209dfd710fe687edb5eb33d1dc48e))
* resolve compile error and unused imports in planner widgets ([d021a41](https://github.com/joelpjoji-mns/1wallet/commit/d021a41ba177e784cb2c7411233cfd0e57cdd9b2))
* Resolve critical SMS/Notification capture bugs, spooling format mismatch, cloud sync deadlocks, and deduplication logic ([85d5e0a](https://github.com/joelpjoji-mns/1wallet/commit/85d5e0aec250653585c749411d2c8b16db30e50f))
* resolve cross-client cloud sync stalls and add honest sync status (v1.0.40) ([#37](https://github.com/joelpjoji-mns/1wallet/issues/37)) ([4758aac](https://github.com/joelpjoji-mns/1wallet/commit/4758aacccc65557a3d311c6cb1e627366db81d80))
* resolve Dart compile error in secure keystore ([8957f46](https://github.com/joelpjoji-mns/1wallet/commit/8957f464539db6f5fe271ee11cf4ace2dd8948ab))
* resolve data loss on force stop and phone lag caused by inbox scan disk thrashing ([ced78dc](https://github.com/joelpjoji-mns/1wallet/commit/ced78dcb9f5590e9438f7383d199314f09903bef))
* resolve duplicate auto-posted records and invalid status bug ([b23d4e4](https://github.com/joelpjoji-mns/1wallet/commit/b23d4e4a2bae656f10d22b6bc690cd1263ee6684))
* resolve glass layout issues, settings crash, and visual glitches ([40f92a3](https://github.com/joelpjoji-mns/1wallet/commit/40f92a38159af408d61cb1d66bcd9e74bded41f9))
* resolve layout exception in target apps screen ([39d5cbe](https://github.com/joelpjoji-mns/1wallet/commit/39d5cbed96307d9907aceadd8a992a55241ec5f6))
* resolve MetricTone.success compile error in loans_screen.dart ([cb933e3](https://github.com/joelpjoji-mns/1wallet/commit/cb933e3170ce0538da902d71b0a2c5a80d68f76c))
* Resolve mismatched bracket in LoginScreen desktop layout ([6624db8](https://github.com/joelpjoji-mns/1wallet/commit/6624db85cecdaebfcfd255cc631c990459eb7a16))
* resolve post now creating duplicate scheduled records ([44c7d1d](https://github.com/joelpjoji-mns/1wallet/commit/44c7d1dec5c7c671a8311d6af061524988c073ff))
* resolve security vulnerabilities and implement secure keystore ([a825c6f](https://github.com/joelpjoji-mns/1wallet/commit/a825c6f63e0bd21b5ca6c29ed3af87a5df343da5))
* resolve text layout and fallback styling errors in settings, restore animated indicator, and fix theme whitening ([b437302](https://github.com/joelpjoji-mns/1wallet/commit/b437302cab0b0c9feac681eadbe3df000ad3fb8f))
* resolve updates screen blank visibility issue ([209f88f](https://github.com/joelpjoji-mns/1wallet/commit/209f88f0a84748982166adf0b49a17ad760bfc11))
* resolve updates screen visibility, calendar modal height constraint and layout, and match home profile icon size ([c1ca7bc](https://github.com/joelpjoji-mns/1wallet/commit/c1ca7bc8ca4353cffc971b35ba35a790bd8c2452))
* revert custom amoled surfaces and trust dependency defaults completely ([7679e2f](https://github.com/joelpjoji-mns/1wallet/commit/7679e2f20e1fd08555aa77713c8ed2dd791d8992))
* safely default DropdownButton values to prevent crashes ([6d3b944](https://github.com/joelpjoji-mns/1wallet/commit/6d3b944c71f65dcb3adc616fdb054f18acc0c736))
* **sms:** add missing trigger words and fix aggressive duplicate blocking ([e9f6024](https://github.com/joelpjoji-mns/1wallet/commit/e9f602409e425fd0a1ac596d368938ff6537d729))
* **store:** mark telephony and camera features optional, bump to 1.0.0+3 ([dd24a92](https://github.com/joelpjoji-mns/1wallet/commit/dd24a92188ebc663273e7d5e9406973025e0f4e6))
* **store:** update promo cards to clean Shipshot diagonal split layout and fix Play Store publish workflow ([3741cbd](https://github.com/joelpjoji-mns/1wallet/commit/3741cbdd9e964074155f2edc94b4b6f2ee972e4e))
* **sync,ledger,settings:** hide home sync banners, fix net/archived/void totals, unify delete, balance opening balances, and stop UI-only sync conflicts (1.0.43+43) ([5d9610d](https://github.com/joelpjoji-mns/1wallet/commit/5d9610d37c02187e77c51f93579fb33debb87301))
* **sync:** fix greyed-out backup picker, record-based conflict protection, immediate cloud sync on restore, and rotating auto-backup ([8d9147c](https://github.com/joelpjoji-mns/1wallet/commit/8d9147c69a7dd319513d562036d904dc25fbcbb8))
* **sync:** implement Last-Write-Wins conflict resolution and add sync progress banner to HomeScreen ([c2bc6b5](https://github.com/joelpjoji-mns/1wallet/commit/c2bc6b5214aadb281e54b97decd24836ce003c10))
* **sync:** multi-tier cloud recovery, auto-backup fallback, and launch recovery escape hatch ([239db70](https://github.com/joelpjoji-mns/1wallet/commit/239db70dc676778e695ceb760b19892630caaae8))
* **sync:** protect cloud wallet from onboarding overwrite and fix startup routing loop ([6ce8036](https://github.com/joelpjoji-mns/1wallet/commit/6ce8036e87d6b6acba1a5cc30a01e95330da6e55))
* **sync:** remove unallowed userDoc keys to satisfy Firestore security rules ([6fe083d](https://github.com/joelpjoji-mns/1wallet/commit/6fe083df842f34ee065e19ea57988127bf33ebe3))
* syntax error in UpdatesScreen layout ([0a8eb4e](https://github.com/joelpjoji-mns/1wallet/commit/0a8eb4ec07fa971001e190288f0a709b86694417))
* **test:** remove obsolete observability imports in perf timeline integration test ([bb0478b](https://github.com/joelpjoji-mns/1wallet/commit/bb0478bae34c19fb640bb5402bfd914872f35d82))
* **test:** resolve pipeline failures by fixing assertions and ui tests ([67bd48d](https://github.com/joelpjoji-mns/1wallet/commit/67bd48d1c2f1a38873221b753eda4756eff6219b))
* **theme,calendar:** dark tint glass, pure black amoled cards, and center fab with island bar ([73a3467](https://github.com/joelpjoji-mns/1wallet/commit/73a34676d419df3eb25bc905c3e2079682d5e01e))
* **theme:** apply the Inter type scale app-wide [skip release] ([c5d53f6](https://github.com/joelpjoji-mns/1wallet/commit/c5d53f653eecd6677f147088ee87b67582ff2026))
* **theme:** eliminate hardcoded white rim and outlines on Island Bar and FAB in dark mode ([115107a](https://github.com/joelpjoji-mns/1wallet/commit/115107a14af767f5bf74d320c214bad65c97e3bf))
* **theme:** reduce island bar and fab outline thickness and whiteness ([3fb7113](https://github.com/joelpjoji-mns/1wallet/commit/3fb7113341b3bdb0650f31a74ed03806837429f9))
* **theme:** remove header button glassmorphism, soften thick outlines, and resolve greyed dropdown/button styles ([52a6278](https://github.com/joelpjoji-mns/1wallet/commit/52a62782416bcb06aeb44c022be057c6efd0c758))
* **theme:** wire card and component outlines and contrast directly, add screenshot attachments to feedback, remove about screen ([190cfb5](https://github.com/joelpjoji-mns/1wallet/commit/190cfb5854dec37aa9a2f0f9711a6b233d51703a))
* **transactions:** inline tags inside search box with full-width text input ([0de5eb3](https://github.com/joelpjoji-mns/1wallet/commit/0de5eb3b5766649cb419cff4ef1a94c0da41e853))
* **transactions:** refine tag box dropdown triggers, remove nested input border, and polish details layout ([afd570d](https://github.com/joelpjoji-mns/1wallet/commit/afd570defc7332315daad1df50a329bec52ff108))
* **transfers:** properly save transfer amount and repair old transfers with missing destination amount ([ce86210](https://github.com/joelpjoji-mns/1wallet/commit/ce86210a5acfd4cccd12401bfe0b005b13c6c10b))
* true background notification scheduling for recurring plans at 10 AM, ignore paused plans ([67468d0](https://github.com/joelpjoji-mns/1wallet/commit/67468d04e5413155f0445e828339715dfd4d1d28))
* **ui-kit:** give AppScreen a Material ancestor and type-scale the kit [skip release] ([eeabbc6](https://github.com/joelpjoji-mns/1wallet/commit/eeabbc61b15df02d92f35f5b43ada46668c41df0))
* **ui:** adapt calendar day selection and bottom sheets across desktop and amoled ([256a8b0](https://github.com/joelpjoji-mns/1wallet/commit/256a8b03a654469abaf1ee44e86cdba3ec000f8b))
* **ui:** align history rows and harden compact layouts ([8e90e09](https://github.com/joelpjoji-mns/1wallet/commit/8e90e09c290c311b74a49b27f8782478f4ce14d0))
* **ui:** align responsive action layouts ([52265a8](https://github.com/joelpjoji-mns/1wallet/commit/52265a83f359e9fe7ee27b405445eaff1f1cbddc))
* **ui:** clean statement notification action layout and robust date range swipe/arrow navigation ([e6da375](https://github.com/joelpjoji-mns/1wallet/commit/e6da375f900ab91fd63f63f22280abdb20205f9d))
* **ui:** elevate AMOLED surface ramp, enable glass cards, and enhance island bar visibility ([7e4f950](https://github.com/joelpjoji-mns/1wallet/commit/7e4f950665cb95b2812f1f631a21b215fe610fb4))
* **ui:** eliminate island nav bar background freezing using live composited liquid glass backdrop ([cfede86](https://github.com/joelpjoji-mns/1wallet/commit/cfede86580368b3258c0a6ad58c8be57a1d8697c))
* **ui:** eliminate light theme glass opacity wash, make offline modal sheet opaque, and update Shipshot promo assets ([6abd965](https://github.com/joelpjoji-mns/1wallet/commit/6abd965aa4ed3671e6ffe59b06388b6b1717e13e))
* **ui:** ensure icon and text colors dynamically adapt to theme mode and accent settings ([e09b74c](https://github.com/joelpjoji-mns/1wallet/commit/e09b74c51fcc748170e30c8448eaeb4db15056f6))
* **ui:** remove narrow-phone and large-text overflows; add route matrix guard [skip release] ([249165f](https://github.com/joelpjoji-mns/1wallet/commit/249165fe940ba1d1ef943523cb2ac7bb65326414))
* **ui:** resolve island nav bar backdrop freeze and restore glassmorphic red FAB ([0dfa6d9](https://github.com/joelpjoji-mns/1wallet/commit/0dfa6d920d4f97fdb86ba06d9df36af466a54d4c))
* **ui:** restore crystal-clear liquid glass island bar and eliminate swipe proxy caching ([e9ed153](https://github.com/joelpjoji-mns/1wallet/commit/e9ed153e06a4a57e27f8ea7990575fd54fbb386d))
* **ui:** revert UI overhaul back to version 2.2.67 ([cedb8b2](https://github.com/joelpjoji-mns/1wallet/commit/cedb8b2f05c8518cc19def2a54c0fac8664795d0))
* **ui:** smooth island bar tab navigation and resolve greyed out action pills ([13cd596](https://github.com/joelpjoji-mns/1wallet/commit/13cd5966fb21e12db4be987babf99ed9f045ff18))
* **ui:** unify hardcoded semantic colors with theme-aware positive/warning/error tones ([16ad67c](https://github.com/joelpjoji-mns/1wallet/commit/16ad67cf834df1764692cc902cf391a3317e3063))
* uncategorized filter covers missing categories (v1.0.31) ([9a5668b](https://github.com/joelpjoji-mns/1wallet/commit/9a5668b571369c7e99688def8b905d845b49a555))
* **updates, accounts:** navigate to account detail on manage when account selected, fix update notification tap navigation and screen auto-check ([f1bdb73](https://github.com/joelpjoji-mns/1wallet/commit/f1bdb734f3d852d553c0c5d78e3927347cc9cef6))
* **updates, sync:** add live firebase cloud verification, fix notification routing, eliminate repeated update alerts, and add download cancel & concurrency guard ([012be40](https://github.com/joelpjoji-mns/1wallet/commit/012be4052c123ef690d0d83f92ae14afb10c20fa))
* **updates:** enable notification tap navigation and home/sidebar update indicators ([0ad8d77](https://github.com/joelpjoji-mns/1wallet/commit/0ad8d772c0b3a83ebcea5ad678c71e30f48a3e89))
* **updates:** preserve release notification icons and install access ([f2aaabc](https://github.com/joelpjoji-mns/1wallet/commit/f2aaabc08d0a384302e7461227ff011e27bd2e77))
* **updates:** prevent duplicate update prompt using semantic versioning and ABI-normalized versionCode; optimize CI Gradle properties ([a784bc0](https://github.com/joelpjoji-mns/1wallet/commit/a784bc094a8b850a3eea6a26b13ad4d05f3c80cb))
* **updates:** recover in-app installs on shipped Android clients ([0f8b01e](https://github.com/joelpjoji-mns/1wallet/commit/0f8b01ef172fe64884b89cf8d6442bfc94e75a2c))
* **updates:** resolve channel permission denied and add GitHub releases candidate fallback ([e267707](https://github.com/joelpjoji-mns/1wallet/commit/e267707e889907fb84dfd4cb1736f77e0edabb42))
* **updates:** restore REQUEST_INSTALL_PACKAGES permission and handle install requests ([34f7144](https://github.com/joelpjoji-mns/1wallet/commit/34f71443b6597797d90bfc6db0cea2b16b602e7a))
* **updates:** trigger update check on launch/resume and streamline UpdatesScreen UI ([deb3146](https://github.com/joelpjoji-mns/1wallet/commit/deb3146c073a8327bd1511f6270c46daa0c9f369))
* use prePayoffLiquid for chart to show peak cash before deduction ([4cd80b3](https://github.com/joelpjoji-mns/1wallet/commit/4cd80b307bbe6f667c5a8d86d6bc69f115335707))
* **web:** enforce read-only pull sync, restore island bar, and release v1.0.41 ([#39](https://github.com/joelpjoji-mns/1wallet/issues/39)) ([0b3864b](https://github.com/joelpjoji-mns/1wallet/commit/0b3864b2467afe4ffa1c5526f7a98b61c04b36e4))
* **widgets:** add widget menu previews, solid background contrast, and deep-link routing paths ([9400584](https://github.com/joelpjoji-mns/1wallet/commit/9400584151912b2a5646d071440e9e60a509da1d))


### Performance Improvements

* add intervals to fl_chart axes to fix massive UI freezing ([cfb36f9](https://github.com/joelpjoji-mns/1wallet/commit/cfb36f968f3abf09cadce3b25ec550034c436ed0))
* downsample chart spots on large ranges to fix lag ([525f8ff](https://github.com/joelpjoji-mns/1wallet/commit/525f8ff23ab9adf9c4845e7c927b4c7a1a5ed058))
* eliminate page transition stutter and add right-swipe drawer gesture on upper dashboard ([b620108](https://github.com/joelpjoji-mns/1wallet/commit/b620108b0cfc88191098c5f4be5323d7ea66ad75))
* enable native 120Hz display mode, remove ShaderMask bottlenecks, and optimize PageView gesture responsiveness ([bc05745](https://github.com/joelpjoji-mns/1wallet/commit/bc05745b50a4ab117639135ae636d6245ebcda69))
* **ledger:** memoize selectors, optimize O(N) passes, and remove duplicate/dead code ([c3c9b47](https://github.com/joelpjoji-mns/1wallet/commit/c3c9b4748c11e2fea2b926fef0231f007fcb8016))
* optimize battery and UI performance across the app ([930748d](https://github.com/joelpjoji-mns/1wallet/commit/930748d99b934a52d355a2b62e6108c45eacf658))
* optimize build memory, isolate deserialization, and widget repaint boundaries ([1c9d146](https://github.com/joelpjoji-mns/1wallet/commit/1c9d146ab02b5013cd45c9062849e1d91d84da03))
* scale X grid interval and block horizontal drag for drawer in home_widgets ([4a36670](https://github.com/joelpjoji-mns/1wallet/commit/4a366707715648a1a4eefb528b1ad62ff1569df7))
* **shell:** snappy page swiping, clamping physics, and tight 200ms island bar animations ([e3f7a84](https://github.com/joelpjoji-mns/1wallet/commit/e3f7a84a1679d8d56f4357a215ba80ad0b3dad71))


### Code Refactoring

* **imports:** completely remove bank profiles, bank names, and make parser and test suites 100% universal ([6f53780](https://github.com/joelpjoji-mns/1wallet/commit/6f53780b1b4782661433ba8256bf1f06f53ecb48))
* redesign credit card billing section with dedicated card and premium GlassCard day picker ([762fa4b](https://github.com/joelpjoji-mns/1wallet/commit/762fa4b0f73a7ba88c8f530b300eff15a215559a))
* remove merchantCategoryRules and learned category suggestions ([e9e7f41](https://github.com/joelpjoji-mns/1wallet/commit/e9e7f412a4842ec3ec822f77ad689c9905f3745f))
* retire redundant capture, sync, and auth plumbing ([320ebd8](https://github.com/joelpjoji-mns/1wallet/commit/320ebd8570a92623e8162fb5205e7f4d5271eade))
* **ui:** converge bespoke page frames on RouteScaffold [skip release] ([df1190f](https://github.com/joelpjoji-mns/1wallet/commit/df1190f5025fbc70acc38f25ea3b181fd1678f25))
* **ui:** converge containers, rows and toggles on the shared kit [skip release] ([87efde9](https://github.com/joelpjoji-mns/1wallet/commit/87efde90872597e89ff824f28bd601167755e129))
* **ui:** map colours onto scheme roles and semantic tokens [skip release] ([fccf11f](https://github.com/joelpjoji-mns/1wallet/commit/fccf11ff92e4c5c050adae9901c01ef977e661c9))
* **ui:** replace literal radii and spacing with tokens [skip release] ([2b6c516](https://github.com/joelpjoji-mns/1wallet/commit/2b6c5168025fdaaaa1e2025f5bb1254238032649))
* **ui:** replace plain Material icon glyphs with rounded variants [skip release] ([a2afd3e](https://github.com/joelpjoji-mns/1wallet/commit/a2afd3ea5dbfe4060fdc8cea940b253115bb914f))
* **ui:** route feedback, loading, empty and error states through the kit [skip release] ([ec3a92f](https://github.com/joelpjoji-mns/1wallet/commit/ec3a92f52d069f616878cb58d547e4c4bff599df))
* **ui:** set every feature text style from the Inter type scale [skip release] ([d0e5fae](https://github.com/joelpjoji-mns/1wallet/commit/d0e5fae3d63c0d3a8aa292c54942e8e72a135803))
* **ui:** standardise translucent colours on withValues(alpha:) [skip release] ([e50d6eb](https://github.com/joelpjoji-mns/1wallet/commit/e50d6eb443d3f25c8bb46635be6bd3c9b5cead8d))
* **ui:** unify buttons, confirmation dialogs and sheets [skip release] ([00678e4](https://github.com/joelpjoji-mns/1wallet/commit/00678e4be75591f9c8b2f8886d3d23d79ce03b70))


### Documentation

* add agent workflow rules ([296e6be](https://github.com/joelpjoji-mns/1wallet/commit/296e6be9e40c4edfc661ad8d9bbe53205b02d1c1))
* add architecture decision records ([3de0e70](https://github.com/joelpjoji-mns/1wallet/commit/3de0e70c957125e5b4c967418e776d9941a11d81))
* add hierarchical AGENTS.md guidebooks and workspace skills across all domains ([ff88622](https://github.com/joelpjoji-mns/1wallet/commit/ff88622f0a7d5a5a385f0e1f9b9b01b7b912b3ad))
* add ledger schema specification and AES-256-GCM backup ADR ([14642b0](https://github.com/joelpjoji-mns/1wallet/commit/14642b07f02060f96d385aa00a4f520f72033395))
* add master architecture, contributing guidelines, and security policies ([3fe51e0](https://github.com/joelpjoji-mns/1wallet/commit/3fe51e0abc62a44c4681cbc357d7dec485b25978))
* add platform and asset AGENTS.md guides; polish empty state actions ([0c3c99d](https://github.com/joelpjoji-mns/1wallet/commit/0c3c99d76e04f700dddd819256f7ae7118e50721))
* add release changelog ([b9480fa](https://github.com/joelpjoji-mns/1wallet/commit/b9480fa984bebbfdfcc0aac6dfdfedc666727926))
* add repository code of conduct ([06fb1d4](https://github.com/joelpjoji-mns/1wallet/commit/06fb1d45e5c92a4d5e66034a971100ad2ab21bc2))
* add Riverpod state management ADR ([c6b764a](https://github.com/joelpjoji-mns/1wallet/commit/c6b764a3b5072cb8c92070bcb34ea2f48582c7ae))
* overhaul README with enhanced visuals, new feature documentation, and workflow diagrams ([7410119](https://github.com/joelpjoji-mns/1wallet/commit/741011976820c40e29c0fbd21e49c7dc435c4f81))
* **pwa:** add .env.example template ([677308f](https://github.com/joelpjoji-mns/1wallet/commit/677308f0d7f4ef5eb205b2898f477949da6f2c5b))
* **recurring:** attach card-notes doc comment to _recurringCardNotes ([025aabe](https://github.com/joelpjoji-mns/1wallet/commit/025aabe6dbfa691ccf28183282655cf8576ab301))
* require Screen Studio visual verification for UI changes ([08924b5](https://github.com/joelpjoji-mns/1wallet/commit/08924b57bff42c569efcc25e4b181e294b052dce))

## [1.0.46] - 2026-12-11

### Fixed
- **MCP Server balance calculation parity (`wallet-snapshot.ts`, `mcp-server.ts`)**: Ported Dart's exact `incomeTypes`, `expenseTypes`, `transferTypes`, `cardPaymentType`, and `debitsSourceAccount` from [ledger_selectors.dart](file:///c:/Users/Joel/Documents/Github/1wallet/lib/src/ledger/ledger_selectors.dart) so `fee`, `interest_out`, `lent`, `investment_buy`, `interest_in`, `cashback`, `borrowed`, and `investment_sell` transactions are accounted for accurately across bank accounts, credit cards, and loans.
- **MCP Server FX lookup & Net Worth parity**: Updated `ExchangeRateRecord` and `rateBetween()` to read snapshot `{base, quote, rate, asOfDate, updatedAt, provider}` records (fixing multi-currency Cash balances and net worth conversion) with Dart's base-currency multi-hop and inferred-rate fallbacks, and excluded `isArchived` accounts from `computeNetWorth()` so `get_wallet_summary` reconciles with `list_accounts`.

## [1.0.45] - 2026-12-11

### Added
- Connected the live **1Wallet MCP & Token API** backend (`mcp-host/` on Vercel) so **Settings → AI & integrations → MCP server** works end-to-end on Android and Firebase Hosting Web without requiring Firebase Blaze billing.

### Fixed
- Added `https://*.vercel.app` to Firebase Hosting CSP `connect-src`, pinned `mcp-host` to Node 22 LTS + `firebase-admin@^13.8.0`, and wired `MCP_BASE_URL` into release builds.

## [1.0.44] - 2026-12-10

### Added
- Added **MCP server** management in **Settings → AI & integrations** (`/settings/mcp`) allowing signed-in users to create per-user **Read-only** or **Read & write** API tokens with working expiration (`1 hour`–`1 year`, `Never`, or custom date/time), instant revocation, cleanup, and copyable MCP JSON setup snippets.
- Implemented Firebase Cloud Functions endpoints (`mcpTokens` and `mcp`) supporting Streamable HTTP MCP JSON-RPC 2.0 and companion `/v1/*` REST routes over Cloud Sync GZip snapshots with SHA-256 token hashing, enforced expiry, scope checks, account deletion fencing, and Firestore rules locking down `/mcpTokens`.

### Fixed
- New loans created in **Loans** now default to `showOnHome: true` with Account visibility toggles so they appear on Home and Accounts automatically.
- Added permanent **Delete loan** flows in both `LoanDetailView` and `LoanForm` (with `confirmAndDeleteAccountPermanently` cleanup across loan accounts, `'finished'`/scheduled/paused EMI plans, dangling `repaymentSourceAccountId`, and `loanPriorityIds`), fixed cross-currency EMI conversion, prevented closed-loan paused EMI duplication, and fixed **Manage** navigation for `overdraft` accounts.

## [1.0.43] - 2026-12-06

### Changed
- Removed all sync status, pending, and stale sync banners above and inside the Home Balance tile (`HomeScreen` and `BalanceHomeWidget`), keeping sync controls cleanly in Settings and Data & Sync.
- Unified account **Archive** and **Soft Delete** into a single **Archive / Unarchive** action (keeping historical records in History and Reports while excluding balances from Total Balance and Net Worth) plus a **Delete account** dialog with checkboxes to choose whether to delete associated transactions, planned payments, and linked loan records (`Settings > Deleted accounts` is now shown only if legacy soft-deleted accounts exist).
- Reorganized `SettingsScreen` into logical sections (General & Appearance, Accounts & Workspace, Privacy & Security, Notifications, Data & Backups, Updates & Support) and added **Balance out opening balances** in both the Account Editor and Settings to convert non-zero opening balances into Uncategorized (Miscellaneous) balancing transactions one day before each account's earliest transaction without changing active balances.

### Fixed
- Excluded archived accounts (`isArchived`) from `countsInTotals` and `countsInNetWorth` while keeping `countsInReports` intact, and fixed `countsInReports` / `countsInTotals` / `countsInNetWorth` for deleted accounts.
- Fixed History's monthly `Balance` (`_monthlyStatsProvider`) leaking `void` transactions into running balances and missing `Cash` multi-currency opening/source balances so it matches `totalBalance`.
- Fixed `Filtered Total` (`_transactionsFlowProvider`), `flowForPeriod`, `SavingsRateHomeWidget` (`Net Saved`), and `CalendarScreen` net totals to consistently respect `account.countsInReports` / `countsInTotals`, skip `finished` and excluded records, and convert amounts using the active display currency rate.
- Fixed cross-device `"two different versions"` sync conflicts caused by local UI preferences (privacy mode, archived toggle, glass settings, home widget filters) or background startup maintenance marking the wallet unsynced; only ledger/synced data changes now set `has_unsynced_changes`, and real-time remote updates arriving during a Web pull are queued instead of dropped.

## [1.0.42] - 2026-12-06

### Fixed
- Hard delete now actually deletes: "Delete forever" in the account editor permanently removes the account together with all of its transactions and planned-payment templates, so a hard-deleted account no longer counts in totals, reports or net worth. The existing "Delete account" action still soft-deletes (restorable from Settings > Deleted accounts), and "Delete permanently" there now also removes planned-payment templates.
- `purgeAccount` now also removes the purged account's planned-payment templates (`FutureGenerationRule`s), so a purged account cannot regenerate planned payments afterwards.

## [1.0.41] - 2026-12-06

### Changed
- Removed the top Home screen `"Synced"` status bar when synced cleanly (and during routine background checks), keeping the Home banner visible only for `"Sync failed"` errors, conflicts, or pending uploads while `"Sync now"` remains available in Settings and Data & Sync.
- Made Google-signed-in Web sessions strictly pull-only / read-only (`isReadOnlyWebProvider`, `CloudSyncState.isReadOnly`, `LedgerController` mutation guard, and hidden add FAB / exchange-rate refresh writes), preventing stale browser caches from triggering two-version cloud sync conflicts against Android while keeping offline local-only Web mode editable.
- Switched Firebase Hosting (`wallet-1a5af.web.app`) from the separate React PWA to the unified Flutter Web build (`build/web` via `scripts/build-web.ps1` and `firebase.json`), so Web serves the exact same Flutter UI as Android.
- Updated web authentication (`AuthRepository`) to use `FirebaseAuth.instance.signInWithPopup` / `reauthenticateWithPopup`, disabled QA email/password shortcuts on `kIsWeb`, added `kIsWeb` safety guards in notifications, app lock, receipt OCR, and hardware-encrypted account details, and added a self-unregistering cleanup service worker (`web/sw.js`) for returning browsers.

### Fixed
- Kept the floating `BottomIslandNavBar` visible in `MainShell`'s wide/desktop layout (`>= 800px`) alongside the sidebar so desktop Web and PWA windows preserve the same bottom island navigation as Android.
- Added `https://*.googleusercontent.com` to Firebase Hosting's `connect-src` CSP (`firebase.json`) so Google profile avatars load cleanly under Flutter CanvasKit XHR image fetches without CSP errors.
- Guarded `BottomIslandNavBar` and `MainShell` against reading `PageController.page` while `positions.length != 1` (and keyed `_mainBody` for breakpoint reparenting), eliminating transient `Bad state: Too many elements` errors on mobile Web and breakpoint resizes.

## [1.0.40] - 2026-12-06

### Fixed
- Fixed cross-client cloud sync stalls caused by merging updates over legacy unallowed user-document keys (`transactionCount`, `accountCount`, `latestTransactionAt`), stale cached Firestore reads in both Flutter and the PWA, and dropped local edits after transient PWA upload failures.
- Added honest sync status indicators, last-synced timestamps, manual `"Sync now"` actions on Home and Settings, plain-language sync error explanations, explicit stale badges when totals may be behind cloud, and reconnect/resume sync retries in both Flutter and the PWA.
- Aligned PWA `finished` transaction status, `card_payment` cashflow exclusion, deleted-history account inclusion, and service-worker app-shell network-first loading with the Flutter ledger.

## [1.0.39] - 2026-12-05

### Added
- Added Android Notification Access (`Auto-Capture (Notifications)`) setup and confirmation prompt in `PermissionsSetupScreen`, plus a `Notification capture` status and action card in `DevicePermissionsScreen`.
- Added `AutoCaptureHubScreen` on `/auto-capture` so **Auto Capture** opens a hub page with dedicated links to **SMS Auto-Capture** (`/import-sms`), **Notification Auto-Capture** (`/notification-capture`), and capture tools.

### Changed
- Removed **Categories**, **Widgets**, and **Import statements** from `AppMainDrawer` and exposed **Categories**, **Dashboard widgets**, and **Import statements** inside **Settings** (`Workspace & organization` and `Data & imports`).

## [1.0.38] - 2026-12-05

### Fixed
- Retired the legacy Android background update worker in `NotificationReceiver` (`MainActivity`, `NotificationReceiver`, `SmsReceiver`) so Google Play Store builds (`PlayStoreUpdateService`) never poll the legacy `appUpdates/android/channels/stable` channel or display false `"Update Available"` top notifications.
- Removed the redundant `AppPanel` wrapper around the `"Use offline"` button on `LoginScreen` (preventing an opaque near-black pill behind it on AMOLED and nested glass shader artifacts during fade-in) and smoothed the lower ambient glow in `LaunchBackdrop`.
- Fixed `OfflineModeSheet` visual issues: removed the sharp 90° inner rectangle inside the rounded checkbox card, pinned the header and action buttons cleanly on compact `320x568` screens with a dedicated right scrollbar gutter, added `Semantics(liveRegion: true)` for inline errors, and strengthened primary `Continue offline` button contrast in Light theme.

## [1.0.37] - 2026-12-05

### Fixed
- Preserved saved `Charged` and `Received` equivalent amounts when editing existing foreign-currency transactions and cross-currency transfers instead of overwriting them with live exchange rates, and scaled them proportionally if only the primary amount is edited.
- Exposed the source account's `Charged` field when entering or editing cross-currency transfers in the destination or a third currency so the main account updates reliably, and switched the displayed currency pill to match the active `Charged` or `Received` field.
- Evaluated pending calculator expressions (`+`, `-`, `x`, `/`) on `Charged`/`Received` fields upon saving, guarded against saving zero-amount foreign entries, and prevented `"To account"` labels from wrapping on compact 320dp screens.
- Fixed cross-currency `card_payment` and `loan_repayment` destination balance calculations (`counterDelta`) and `AddRecordScreen` saving without requiring a manual category.
- Fixed single-currency cash accounts ignoring custom `Charged` amounts, stale inverse exchange rates shadowing newer manual rates, and missing-rate currency fallbacks in transaction/capture/recurring writes.

## [1.0.36] - 2026-12-04

### Changed
- Set **Regular** as the default liquid glass finish across all surfaces.
- Renamed **Workflows** to **Automations** in the navigation drawer.
- Compacted vertical padding and spacing in the Home Balance tile and its Income/Expense panels by 25% without changing text sizes.
- Removed the duplicate delete button from the Account Detail header (the bottom Danger Zone Archive/Delete controls remain).

### Fixed
- Overhauled SMS and notification capture parsing and account matching: added Monzo's `co.uk.getmondo` package ID, preserved app package/name and SMS sender metadata, filtered generic financial stop-words (`card`, `account`, `bank`, etc.) so notifications like `"on your card today"` never falsely match unrelated accounts such as `Oyster Card`, fixed merchant extraction before colons and English stop-phrases, stripped balance/limit clauses before amount extraction, prioritized `"sent you"` P2P income detection, and prevented two-leg transfer SMSes from swallowing each other as duplicates.
- Added single-message `From → To` transfer detection in the parser and Review Queue.
- Filtered zero-net tags out of the Tag Breakdown widget and native Android tag cloud snapshot.
- Fixed the App updates & version checking `CircularProgressIndicator` stretching into an oval inside `AppGroupedTile`.

## [1.0.35] - 2026-12-04

### Removed
- Removed the top-of-screen `MaterialBanner` feedback popup (`showAppSnackBar`) and its Dismiss button across all screens, so dismissing items, saving settings, or deleting records completes quietly without an alert banner under the header.

## [1.0.34] - 2026-11-30

### Changed
- Redesigned all 18 Android launcher widgets with native, responsive text and layouts, coordinated light/dark styling, useful size-dependent detail, and real Add expense, Income, Scan and Review actions.
- Launcher widgets now follow the existing Flutter cards: shared actual theme palettes and custom/system accents, Inter typography, matching purpose icons, tinted icon tiles and 14dp corners. Native panels replace Flutter-only backdrop blur.
- Each widget now has launcher configuration for device/light/dark appearance and hiding wallet information. Dashboard cards and their gallery are unchanged.
- Native selector previews match the new light/dark design. Compact widgets identify their displayed account, record, group, category or tag; tall narrow Quick actions expose additional full-width actions.

### Fixed
- Native widgets no longer crop a fixed Flutter bitmap when resized. Widget updates publish a single offline snapshot and resize callbacks select content for the space and system font size.
- Privacy mode, app lock, sign-out and wallet-loading/error states no longer expose old financial widget data. Widget snapshots are excluded from Android backup and device transfer.
- Removed invented safe-spend budgets, cash-burn defaults and best streaks. Missing exchange rates and undefined financial ratios show unavailable states; negative savings remain negative. Transfers and card payments no longer distort the native net-worth trend.
- Missing credit limits no longer imply zero limits or a misleading utilization ratio. Spending today resets the current no-spend streak without erasing its best observed run.
- Native monetary text now uses measured font and row budgets, including international glyphs and enlarged fonts, without truncating financial digits. Restored widgets without local settings default to hidden, and background updates cannot overwrite newer privacy settings.

## [1.0.33] - 2026-11-29

### Fixed
- Credit card bill payments (including imported ones) no longer count as spending or show up as Uncategorized. They still lower the paying account and reduce the card balance, like a transfer; the card purchases were already counted as expenses. History's Transfer filter now includes them.
- Editing a card bill payment showed the Expense tab as selected; it now shows a Card tab, so tapping around no longer turns it into a plain expense.

## [1.0.32] - 2026-11-28

### Changed
- The Google Play update popup now opens whenever Play has a new version. The app asks Play on every launch and return to the app, at most once every 15 minutes, instead of once per calendar day. Builds Play can never update (sideloaded) still pause checks for the day.
- On a record's details, tapping a tag, the category or an account opens History filtered to it (all dates). Use Edit to change the record.

## [1.0.31] - 2026-11-28

### Fixed
- Tapping Uncategorized in the home Categories widget showed no records. Records whose category id no longer exists (left by older imports) now count as uncategorized in History, Calendar and Workflows, matching the widget.

### Changed
- One-time repair on first launch: expense records with no category, or a category that no longer exists, move to Miscellaneous > Uncategorized. This temporary migration (lib/src/data/uncategorized_repair.dart) is marked for removal in a later release.

## [1.0.30] - 2026-11-29

### Added
- Home widgets open History with the same filters they show: period (including Last month, 2 weeks and 1 year as exact date ranges), type, category with all its subcategories, and tag.
- Top categories: tapping a category or subcategory opens History for it and the widget's time range. "(Direct)" rows match only the parent category, and Uncategorized opens uncategorized records.
- Tag breakdown chips, Savings rate income and expense tiles, Weekend vs weekday, and Unusual spending rows now link to their records.

### Fixed
- The category widget rolls sub-subcategories into their top-level subcategory, so the amount shown matches what History lists.

## [1.0.29] - 2026-11-28

### Changed

- Workflows: removed the overlapping "Tag subscriptions" and "Spot refunds" templates (same as "Auto-tag by keywords" with words filled in) and "Review captured records" (duplicated the Review inbox).

## [1.0.28] - 2026-11-30

### Added
- Workflows can be limited to several accounts and categories at once (subcategories included, or "Uncategorized"), skip chosen accounts, categories or tags, require any of a set of tags, ignore records containing chosen words, and cap the amount with a maximum.
- Workflows can remove tags, with a new "Auto-remove tags" template.
- Tapping an account in Settings › Deleted accounts opens its records in History.
- Workflows can require all keywords instead of any, and match keywords that a name or note starts with or is exactly.
- Workflows can be limited to where a record came from (by hand, SMS, notifications, statement imports, planned payments, receipt scans), to chosen weekdays, to a date window, or to foreign-currency records.
- Workflows can append a note, and a rule can stop the automations after it once it changes a record.
- Workflows can be reordered, duplicated (as a paused copy) and all run over existing records at once.
- New Workflows templates, grouped into Organize, Spot patterns and Tax & reports: Add a note, Tag subscriptions, Weekend spending, Tag a trip, Foreign currency, Spot refunds and Review captured records.

### Changed
- Archived accounts count in balances, reports and net worth according to their own "include" settings, instead of always being left out.

## [1.0.27] - 2026-11-29

### Added
- Workflows (drawer › Tools › Workflows): automations that run on every new record. Match comma-separated keywords (case-insensitive by default, optional match case and whole words) in the name or notes, filtered by record type, account and a minimum amount; then add tags, set a category, rename the payee, mark tax-deductible or reimbursable, or keep the record out of reports. Templates, a live preview and an optional one-time update of existing records are included. Rules are part of backups and cloud sync.
- Settings › Deleted accounts can delete an account permanently, together with its records, transfers and planned payments.

### Changed
- Settings merges "Feature guides" and "Explore all workflows" into one entry.
- App updates go straight to the Play Store update flow; the custom "update found" sheet is gone.
- Dashboard card corner controls (date range, currency) are 25% larger.
- History filter buttons are 30% shorter.
## [1.0.26] - 2026-11-28

### Added
- Settings › Deleted accounts lists accounts and loans deleted with history; each can be restored. Restored EMI plans stay paused.
- Loan lifecycle actions: Part payment, Pay off (prefilled foreclosure of the full outstanding amount), Close loan and Reopen loan. A loan closes automatically once paid off; a reopened paid-off loan stays open.
- Removing an account offers Archive (hidden, toggle in Settings) or Delete.
- Closed loans appear greyed out in a Closed loans section.

### Changed
- Dashboard card controls (date, currency) always stay on the title line and scale down on narrow phones.
- The Balance card no longer reserves space for the currency list when there is only one currency.
- The All accounts Manage button is 25% shorter.
- Dialog and action buttons stay side by side instead of stacking vertically.
- Deleted accounts that have history always count in totals, reports and net worth.

### Fixed
- Onboarding guide text uses theme text styles instead of raw font sizes.

## [1.0.25] - 2026-11-28

### Changed
- Dashboard corner controls are 25% smaller (text, icons and padding). Date and currency controls stay together on one line, scaling down together when necessary.
- Floating snackbars throughout the app are replaced by inline feedback that does not overlay content; error messages and Undo remain available.
- Choose color uses the selected account color with a contrasting label. The account icon opens the same color picker.
- Planned payment cards and details show title/amount, then category hierarchy/due date on one line, then schedule/account. Account names use the light accent color.
- Removed redundant day-count urgency badges while retaining the red left-edge accent.

### Fixed
- Long categories no longer push scheduled-payment metadata out of order.
- Update messages no longer promise an entirely custom/background update. Google Play's consent and installation screens remain required.

## [1.0.24] - 2026-11-27

### Changed
- Home widget currency and date-range dropdowns are taller, with larger text and icons; on compact phones the date pill moves below the title.
- Tag breakdown shows the net amount per tag (income minus expenses), signed and coloured.
- All accounts tiles are shorter, and single-currency balances sit centred in the space under the name.
- Active History filter buttons are shown in the accent colour.
- Hide from All accounts in account details is now a switch matching the other toggles.

### Fixed
- Planned payment cards no longer truncate titles while space is free, keep "Skipped" labels on one line beside their icon, and place the due-soon badge on the status line instead of an extra row.
- Loan details and loan cards showed "Paid: 0" despite posted repayments; paid now sums actual repayments.

## [1.0.23] - 2026-11-27

### Changed
- Credit utilization now opens with a total credit summary: the combined percentage used across all credit cards with a limit, a progress bar, the amount used out of the total limit and the credit still available. The per-card list underneath has even spacing.
- The Account groups widget was redesigned: each group shows its account-type icon, the number of accounts and a bar comparing its size with the largest group. The header counts all accounts and groups, and rows are evenly spaced without dividers. Savings, investment and loan accounts get their own icons.
- The account deletion screen was redesigned with a status header, a step checklist (cloud data, sign-in credentials, this device) showing waiting, in-progress, done or failed for each step, a separate privacy note and a full-width action button.

## [1.0.22] - 2026-11-27

### Added
- Google Play updates now use a custom 1Wallet update sheet with a live download progress bar (percentage and MB downloaded). After you tap Update now and confirm Google Play's one-time prompt, the update downloads in the background, then installs and restarts the app automatically, with no Later step. The sheet only appears after the app is unlocked.

### Changed
- The automatic Google Play update check runs at most once per calendar day when the app opens or returns to the foreground. Several opens on the same day, or returning after days away, trigger only one check. Failed checks retry after 3 hours, sideloaded builds stop checking for the day, and an update that already downloaded installs instead of downloading again.
- Planned payment cards show the schedule and account on one line (for example "Every 2 months on 17 from HDFC Savings", or "into" for income), spanning the card width. The plan's notes appear underneath across the full card and wrap onto more lines only when needed; notes that just repeat the plan name or were written by the app are hidden.

### Fixed
- Tapping Skip next on a planned payment more than once no longer records the same skipped occurrence twice.
- Loan repayment history no longer lists skipped EMIs or counts them as posted repayments.
- One-time planned payments read "One-time" instead of "Every 1 once".

## [1.0.21] - 2026-11-27

### Added
- Pulling down to refresh the Review inbox now also scans the last day of SMS and the active notifications from monitored apps, adding any new transactions. It runs silently, only for capture sources that are switched on and already permitted, and never brings back items that were already confirmed or dismissed.

## [1.0.20] - 2026-11-27

### Fixed
- The "Tour progress is saved on this device. Cloud sync is unavailable." message no longer pops up repeatedly. Tour progress is saved on the device first and its background cloud sync is now silent: it skips the cloud when nothing has changed (instead of a server transaction on every tour step, hint and app resume) and allows 20 seconds instead of 5 for a reconnecting network.

## [1.0.19] - 2026-11-27

### Changed
- The account editor's "Show on home" switch is now a "Hide from All accounts" tick box, which keeps the account off the All accounts home tile.
- Close account and Delete account sit side by side on one line. On narrow phones the labels shorten to Close and Delete.
- Review inbox cards are more compact with the same details: no divider, and an equal-width action row (Dismiss/Confirm/View) of full-height buttons along the bottom instead of small pills at the edges. Titles and captured text keep their full line limits.
- Button labels are always one line. When space is tight a button drops its icon first, and action rows move buttons onto a new row instead of wrapping a label (for example, Confirm no longer breaks into "Confir / m").
- The Balance tile's date range and currency controls now sit at the right edge of the tile header.
- Captured transactions in the Review inbox show the account and suggested category side by side on one line.

## [1.0.18] - 2026-11-27

### Added
- Payday countdown home widget: days until the next active salary plan (calendar-day counts, late salaries with a 7-day grace before rolling forward and flagging missed pay), pay-cycle progress, bills due before payday and what is left after them, with Record/View actions and an option to pin one of several salary plans.
- Next card bill home widget: the soonest unpaid credit-card bill with due-in/overdue/paid status, a warning when it falls before payday, and other cards' upcoming bills.
- Unusual spending home widget: categories whose month-to-date spend is well above or below their average for the same point in recent months, ignoring transfers and tiny categories and waiting for two months of history.
- The new widgets appear at the bottom of the dashboard, including for existing layouts, and can be reordered or hidden from Manage widgets.
- Browser Screen Studio with phone-sized previews and grouped live artboards of the actual Flutter screens, searchable routes, workflow shortcuts, appearance and empty-wallet controls, and disposable offline sample data.
- Rich Screen Studio sample wallet with multi-year activity, multicurrency accounts, linked planned-payment history, active and paid-off loans, populated capture review, and all supported bill-notification scenarios.

### Changed
- Custom date ranges (History, home widgets, balance period and widget manager) now open a compact calendar popup instead of a full-screen picker. Tap a start and end day, switch months or jump to a year, then Apply; a single day selects a one-day range. Days between the start and end are highlighted as one continuous band, and Clear, Cancel and Apply are equal-width buttons.
- Every app button (filled, outlined, text and elevated, including dialog actions such as Apply, Cancel and Post now) now uses the accent glass pill style of the home widget "Manage" action. Primary actions use a slightly stronger tint, and destructive actions use the same glass in the error colour.

### Fixed
- Loan repayment history and payment counts exclude paused and completed EMI plan templates instead of displaying them as additional posted repayments.
- Review & Inbox notification cards: overdue planned payments are flagged and styled as overdue with "was due" wording, alerts show their actual due date instead of "just now", titles wrap to two lines, large amounts scale down instead of truncating, card-due alerts keep the full account name and amount, action buttons are spread across the card, the unread accent spans the full card height, and transfer cards drop the redundant chip and orphaned arrow.
- Review capture and planned-payment actions now wrap to available phone width instead of isolating Confirm or Post now on a full-width row.
- Planned-payment lists, details and payment history share consistent header sizing and alignment, keeping amounts and due dates beside titles rather than moving them onto separate full-width rows. Titles stay on one line and truncate with an ellipsis.
- Planned details align the schedule status and cadence across the header and combine payment totals, next payment and accounts into one compact information panel.
- The planned summary again shows Net, Income and Expense on a single row in three separate boxes instead of wrapping onto a second line; only accessibility text sizes stack them.
- Deleted accounts no longer come back: editing a deleted loan from Past loans used to clear its deleted flag and resurface it under Accounts. Deleted loans are no longer listed, and saving an account always preserves deletion.
- Deleting an account is no longer blocked by planned payments you cannot see (EMIs of paid-off or archived loans, or plans tied to deleted accounts). The "Cannot delete account" dialog now names the blocking plans and links to Planned payments.
- Plans tied to deleted accounts are hidden from Planned payments, CSV imports never land in deleted accounts, and the web app hides deleted accounts instead of offering to unarchive them.

## [1.0.17] - 2026-11-26

### Added
- Complete rewrite of the app tour into an uninterrupted, interactive story flow guiding first-time setup across Dashboard, Logging, History, Calendar, Accounts, and Settings.
- Compact glass coach marks with illuminated neon spotlight beacons, animated pointers, and inline interactive sample previews on every core screen.
- Interactive Calendar month-end net forecasting allowing users to jump to the next month to see planned balance projections, plus one-tap day cell inspection opening sample transactions.

### Changed
- App tour is now a non-optional guided onboarding experience ensuring all users learn core capabilities before managing live finances.
- Replaced separated "basics" vs "phase 2" flows with a single cohesive narrative.

### Fixed
- Smooth anchoring and responsive card positioning for coach marks on all device viewport heights.
- Proper clean-up and navigation handling during sample day transactions sheet dismissal.

## [1.0.16] - 2026-11-26

### Added
- A skippable, resumable overlay tour introduces the dashboard, accounts, records, history, calendar and settings after first-account setup. Compact measured coach marks guide real actions; Settings offers full and individual workflow replays.
- Tour progress is isolated per account and syncs introductory steps and dismissed hints through an owner-only Firestore document for signed-in users; individual replays remain device-local.
- Optional feature guides introduce the review inbox, statement imports and planned payments without unsolicited first-visit popups.

### Changed
- New offline and signed-in wallets complete setup with at least one account before an optional tour. Existing wallets no longer receive unsolicited welcome, first-visit or resume popups.
- Replaced large tour panels with compact, measured coach marks and animated arrows. Added real-route guides and isolated interactive samples for plans, loans, forecast, credentials, account matching, inbox notifications and calendar day sheets; all workflows are replayable from Settings.
- Permission setup explains that access is optional and can be skipped without requesting device permissions.
- Raised the floating island navigation bar by 4 logical pixels on mobile.

### Fixed
- Onboarding accepts negative opening balances, explains invalid entries, protects existing wallets, and keeps drafts available if setup cannot be saved.
- Added breathing room to onboarding and dashboard cards; account forms, picker rows, and capture diagnostics adapt to large text instead of squeezing controls together. Empty account and history actions can scroll clear of the bottom navigation.
- Onboarding account colors have larger touch targets and announce their names and selection to screen readers.
- The custom color picker fits compact and landscape screens without clipping its controls and keeps edits when the viewport changes.
- Settings profile and privacy controls, appearance previews, and the planned-payment summary keep labels and amounts readable on compact screens and with larger text.
- Calendar historical balances use the correct local-day boundaries, and calendar dates and navigation actions have clearer screen-reader labels.
- Dashboard currency breakdowns retain negative balances, while dashboard summaries and transaction selectors reflow for larger text.
- Opening an add-record link with different draft parameters now opens the requested draft instead of retaining the previous one.
- Reduced-motion settings are respected during launch transitions, and permission failures provide recoverable feedback.

## [1.0.15] - 2026-11-25

### Added
- Planned details show the actual amount spent, paid, received, or transferred so far. Count-limited plans show payment progress; ongoing plans show totals without a progress bar, and date-limited plans show their end date. Existing loan payoff progress is preserved, and amounts/date/account details remain readable at enlarged text sizes.
- Offline-only mode ("Use without an account"):
  - Run 1Wallet entirely on the device with no Google sign-in, Firebase account, or cloud sync.
  - Includes an explicit consent sheet, offline status in Settings and Sync, and encrypted backup export/import shortcuts.
- "Back up & sync with Google" upgrade for offline wallets:
  - Moves the wallet to a Google account with no data loss.
  - If the account already has a cloud wallet, the user explicitly chooses to keep this device's wallet, use the cloud wallet, or merge both.
- Offline wallets can sign out from Settings or the drawer. After confirmation, this erases the device-only wallet and returns to sign-in, so you no longer need to clear app data in system settings.

### Changed
- The Clear glass finish is now the default for every component, including the island bar, menus, and toolbars. Menus keep a denser tint for legibility.

### Fixed
- Planned-payment and loan details use a compact three-line header (name; subtitle with the amount on the right; status/frequency), a tighter "…so far" summary with a visible progress track, and compact metric tiles. The payment count and end date sit flush with the summary's right edge. Loan actions pair only when their labels fit on one line.
- Summary tiles on Loans, Categories, Currencies, Cards, Imports, Data & Sync, and Data backup keep amounts whole instead of ellipsising, share equal heights, and stack at large text. Section headers, label/value rows, and card tiles no longer break words mid-way at 200% text.
- Login restores full welcome branding on standard phones and balances the action placement without hiding the footer or adding unnecessary scrolling. History uses three equal filter columns and drops the period arrows beside search (swipe the date filter to step periods); Calendar keeps category/account filters side by side. Large-text controls retain full accessible names, and Tags is disabled when no tags exist.
- The welcome screen fits normal phone viewports without scrolling and keeps its privacy footer visible. Short/large-text entry, recovery, and lock screens retain a safe overflow fallback; onboarding and setup pages no longer overscroll when their content fits.
- Loan, planned-payment, capture, and permission actions use aligned, responsive button groups instead of uneven rows.
- Review-queue actions use the same responsive grouping and stack when narrow widths would wrap their labels.
- History filters wrap into visible rows instead of clipping the horizontally scrolling filter strip; large transaction-detail amounts stay on one line.
- Loan detail's scheduled-payment button and next-EMI tile open the correct planned-payment screen.
- Planned-payment details give the name, status, and amounts room to wrap instead of squeezing or truncating them at enlarged text sizes.
- Loan repayment history uses the same full-width grouped rows and page gutters as History, rather than nesting smaller transaction cards inside another panel.
- Native home-widget previews receive explicit render dimensions so Android can generate their bitmaps without infinite-height layout errors.
- Loan, planned-payment, review, capture, feedback, import, and settings actions reflow or use clearer short labels so their text stays on one line in the tested compact layouts.
- Dashboard summaries and transaction rows reflow at larger text sizes instead of squeezing payment details and amounts together.
- Transaction entry keeps the keypad and detail fields reachable on short screens and when the keyboard is open; calculator keys retain usable touch targets.
- Onboarding, cloud-wallet recovery, glass previews, offline consent, and the unknown-route screen adapt to narrow screens and enlarged text.
- Account tiles expose their full names and selection action together to screen readers.
- Planned-payment names have more room, with amounts and due status reflowing on narrow screens.
- Forecast charts keep currency and date labels readable and distinguishable, including multiple dates in the same year. Grouped payoff markers fit their labels at larger text sizes, and zoom controls no longer cover the axis.
- Card icons remain visible when a custom account color has poor contrast with the current theme.
- The drawer privacy switch shows its full label without a redundant on/off suffix.
- Clearing or signing out of an offline wallet no longer fails on Android when an auto-backup left by a previous install cannot be deleted.
- Prevented a startup race when permissions, onboarding, or wallet ownership change before deferred setup runs.
- Prevented an Android widget-sync exception during Flutter web startup.
- Error and status messages are visible again in light and dark themes.
- Appearance settings and transaction-type controls adapt to narrow screens and larger text.
- The calendar scrolls on compact and landscape screens, and the balance header adapts to narrow widths.
- Calendar days can scroll clear of the floating add action when large navigation labels prevent docking.
- Calendar filter and dashboard headings wrap instead of truncating, and the calculator backspace has an accessible label.
- Shortened backup and recurring controls, and restored contrast to unselected glass-finish badges.
- Loan amount fields stack on narrow screens so their labels remain readable.
- Recurring amount and currency controls reflow at large text sizes.
- Opening-balance guidance wraps fully at larger text sizes.
- Currency breakdown chips grow with accessibility text instead of clipping.
- Dashboard account tiles keep account names on one line, use two-dot truncation to show more of long names, and share a uniform height; tiles grow with larger text instead of clipping, and dashboard subtitles reflow.
- The "Cloud wallet found" recovery screen now offers sign-out, and erasing or resetting the local wallet clears stale unsynced-change flags so cloud restore is no longer blocked.
- The Google sign-in label keeps comfortable button padding at larger text sizes.
- Picker rows such as onboarding currency selection are announced as separate buttons.
- Navigation tabs announce their labels once to screen readers.
- Compact action buttons provide 48 dp minimum targets without duplicating their accessible labels.
- At large text sizes, navigation keeps the selected label readable and exposes every tab to screen readers.
- The calendar menu and title are exposed as separate accessibility elements.
- The empty transaction history remains accessible in landscape.
- Tab deep links now select the requested tab and safely fall back to the first tab for invalid indexes.
- Reopening the same tab deep link selects that tab even after switching locally.
- Importing a backup created by another account now re-owns it to the importing offline wallet instead of keeping the foreign account id.
- Background SMS/notification polling now follows the active device wallet owner.

## [2.1.0] - 2026-10-26

### Added
- Comprehensive hierarchical `AGENTS.md` and architectural playbooks across all repository directories.
- Three workspace AI skills in `.agents/skills/`: `1wallet-architecture`, `1wallet-state-and-sync`, and `1wallet-test-runner`.
- Granular domain rules in `.agents/rules/` for financial math, Riverpod state, and offline synchronization.
- Architectural Decision Records (`doc/adr/`) documenting integer minor units, offline sync, and encryption.
- GitHub issue templates for bug reporting and feature requests.
- Centered empty-state components with contextual action icons across accounts, search, and transactions.

### Changed
- Improved `AppTopFadeMask` passthrough layout behavior during list scrolling.
- Hardened Firestore security rules with comprehensive emulator test coverage.

### Fixed
- Fixed empty search view clipping on narrow mobile screens.
- Prevented potential divide-by-zero errors in credit card utilization calculations when credit limit is zero.

---

## [2.0.0] - 2026-09-20

### Added
- Complete Flutter 3.x cross-platform rewrite with Material 3 styling and liquid glass widgets.
- Companion Progressive Web App (React 19 + TypeScript + Vite) in `pwa/`.
- Offline-first Cloud Firestore snapshot synchronization engine with `CloudSyncWriteGuard`.
- On-device Google ML Kit text recognition for camera and gallery receipt capture.
- Android SMS and banking notification spooler with comprehensive regex extraction engine.
- Multi-currency portfolio consolidation with historical and real-time exchange rate caching.
- Biometric hardware app lock (`local_auth`) and AES-256-GCM local encrypted backups.

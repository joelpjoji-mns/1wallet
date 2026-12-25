Feature: Repository Audit Security, Parity, and Config Invariants
  As a 1Wallet maintainer
  I want executable BDD guards covering security, CI, native, MCP, and sync invariants
  So that audited bug classes can never silently regress across releases

  Scenario: Android backup rules exclude plaintext financial and capture stores
    Given the repository configuration files are loaded
    Then AndroidManifest disables allowBackup and both backup XML rules exclude plaintext stores

  Scenario: Native capture receivers scrub ignored message text and enforce lockscreen privacy
    Given the repository configuration files are loaded
    Then SMS and notification receivers redact ignored rawText, set VISIBILITY_PRIVATE, and match whole words

  Scenario: iOS release workflow supplies production Firebase and backend configuration
    Given the repository configuration files are loaded
    Then ios-release workflow provides GOOGLE_WEB_CLIENT_ID, backend URLs, permissions, and analyze checks

  Scenario: Mobile navigation and UI chrome avoid dead routes and GlassAppBar scroll blur
    Given the repository configuration files are loaded
    Then device permissions never routes to removed imports and every GlassAppBar disables automatic blur

  Scenario: MainActivity sanitizes deep links and supports FLAG_SECURE
    Given the repository configuration files are loaded
    Then MainActivity validates internal routes and configures FLAG_SECURE

  Scenario: MCP host and Firebase Functions maintain runtime override and shared core parity
    Given the repository configuration files are loaded
    Then both MCP packages require Node 24+, override jwks-rsa to 3.2.2, keep jose below 6, and share identical core files

  Scenario: Cloud sync pull guard is immune to peer clock skew when cloudRevision matches
    Given the repository configuration files are loaded
    Then equal cloudRevision with a newer peer timestamp does not trigger a false pull

  Scenario: Monthly recurrence sorts last-day sentinel after positive days of month
    Given the repository configuration files are loaded
    Then advancing monthly recurrence with days -1 and 1 from January 31 lands on February 1

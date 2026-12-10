param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    $sourceConfig = Join-Path $root 'config.env'
    if (-not (Test-Path $sourceConfig)) {
        throw 'Missing config.env at repo root. Cannot build production Flutter Web bundle without Firebase client config.'
    }

    $allowedKeys = @(
        'FIREBASE_API_KEY',
        'FIREBASE_AUTH_DOMAIN',
        'FIREBASE_PROJECT_ID',
        'FIREBASE_STORAGE_BUCKET',
        'FIREBASE_MESSAGING_SENDER_ID',
        'FIREBASE_APP_ID',
        'GOOGLE_WEB_CLIENT_ID',
        'FUNCTIONS_BASE_URL',
        'MCP_BASE_URL',
        'MCP_SERVER_URL',
        'ACCOUNT_DELETION_BASE_URL'
    )
    $requiredKeys = @(
        'FIREBASE_API_KEY',
        'FIREBASE_PROJECT_ID',
        'FIREBASE_APP_ID',
        'FIREBASE_MESSAGING_SENDER_ID'
    )

    $parsed = @{}
    foreach ($line in Get-Content -LiteralPath $sourceConfig -Encoding UTF8) {
        if ($line -match '^\s*([A-Za-z0-9_]+)\s*=(.*)$') {
            $key = $Matches[1].Trim()
            $val = $Matches[2].Trim()
            if ($allowedKeys -contains $key -and $val.Length -gt 0) {
                $parsed[$key] = $val
            }
        }
    }

    foreach ($req in $requiredKeys) {
        if (-not $parsed.ContainsKey($req)) {
            throw "Required key $req is missing or empty in config.env."
        }
    }

    flutter build web --release --no-wasm-dry-run --no-web-resources-cdn
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter web build failed with exit code $LASTEXITCODE."
    }

    # Overwrite bundled config.env in build\web with strictly public client keys
    # so local QA / emulator variables never ship to Firebase Hosting.
    $webConfigAsset = Join-Path $root 'build\web\assets\config.env'
    $sanitizedLines = foreach ($key in $allowedKeys) {
        if ($parsed.ContainsKey($key)) {
            "$key=$($parsed[$key])"
        }
    }
    Set-Content -LiteralPath $webConfigAsset -Value $sanitizedLines -Encoding UTF8

    $written = Get-Content -LiteralPath $webConfigAsset -Raw
    if ($written -match 'ONEWALLET_QA_|PASSWORD|EMULATOR') {
        Remove-Item -LiteralPath $webConfigAsset -Force
        throw 'Aborted: sensitive or emulator keys detected in sanitized web config.env.'
    }

    # Replace Flutter's deprecated cache-first service worker with a cleanup
    # worker and drop serviceWorkerSettings from flutter_bootstrap.js so HTTP
    # headers (CSP) and live bundles are never pinned behind stale SW caches.
    $cleanupSw = Join-Path $root 'web\sw.js'
    $flutterSw = Join-Path $root 'build\web\flutter_service_worker.js'
    if (Test-Path $cleanupSw) {
        Copy-Item -LiteralPath $cleanupSw -Destination $flutterSw -Force
    }
    $bootstrapPath = Join-Path $root 'build\web\flutter_bootstrap.js'
    if (Test-Path $bootstrapPath) {
        $bootstrap = Get-Content -LiteralPath $bootstrapPath -Raw -Encoding UTF8
        $bootstrap = $bootstrap -replace '_flutter\.loader\.load\(\{\s*serviceWorkerSettings:\s*\{[^}]*\}\s*\}\);', '_flutter.loader.load();'
        Set-Content -LiteralPath $bootstrapPath -Value $bootstrap -Encoding UTF8 -NoNewline
    }

    Write-Host 'Flutter Web release built at build\web with sanitized public client config.'
} finally {
    Pop-Location
}

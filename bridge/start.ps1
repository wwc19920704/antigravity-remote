# Start Antigravity Remote Bridge Server
# Run this from an Antigravity terminal so ANTIGRAVITY_LS_ADDRESS and ANTIGRAVITY_CSRF_TOKEN are inherited.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
node .\server.js

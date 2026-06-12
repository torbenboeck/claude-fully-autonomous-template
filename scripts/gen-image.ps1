# Thin PowerShell wrapper around the Node image generator.
param([Parameter(ValueFromRemainingArguments=$true)] $Args)
Set-Location (Split-Path -Parent $PSScriptRoot)
& node scripts/gen-image.mjs @Args
exit $LASTEXITCODE

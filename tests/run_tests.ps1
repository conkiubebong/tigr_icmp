# Runs every test of tigr_icmp from a clean checkout.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 [-Daomai PATH] [-NoLinux] [-NetPath DIR]
# tigr_net comes from the sibling checkout unless -NetPath points elsewhere.
#  1. tests/test_codec.tg    the message codec against Go x/net/icmp and Rust pnet_packet vectors (daomai run)
#  2. tests/test_engine.tg   the sans-IO ping and traceroute engine against scripted messages (daomai run)
#  3. tests/test_winping.tg  unprivileged ping and traceroute through iphlpapi, loopback only (native build, Windows)
#  4. the codec and engine tests as linux-x64 builds run in WSL (native code of the Linux back end)
#  5. tests/run_netns.ps1    raw and datagram ICMP sockets, ping and traceroute across three network
#                            namespaces, as root in WSL (skipped with -NoLinux)
param([string]$Daomai = $(if ($env:DAOMAI) { $env:DAOMAI } else { 'daomai' }), [switch]$NoLinux, [string]$NetPath = '')
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('tigr_icmp-tests-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tmp | Out-Null
Set-Location $root
$fail = 0
if ($NetPath -eq '') { $NetPath = Join-Path (Split-Path -Parent $root) 'tigr_net' }
Write-Host '== test_codec (daomai run)'
& $Daomai run --path $root --path $NetPath tests/test_codec.tg; if ($LASTEXITCODE -ne 0) { $fail++ }
Write-Host '== test_engine (daomai run)'
& $Daomai run --path $root --path $NetPath tests/test_engine.tg; if ($LASTEXITCODE -ne 0) { $fail++ }
Write-Host '== test_winping (windows-x64)'
& $Daomai build tests/test_winping.tg --path $root --path $NetPath -o "$tmp\twp.exe"
if ($LASTEXITCODE -ne 0) { $fail++ } else { & "$tmp\twp.exe"; if ($LASTEXITCODE -ne 0) { $fail++ } }
# The Linux steps need a WSL distribution; wsl.exe alone (as on CI runners) is not enough.
if (-not $NoLinux) { if (Get-Command wsl -ErrorAction SilentlyContinue) { wsl -- true *> $null }; if (-not (Get-Command wsl -ErrorAction SilentlyContinue) -or $LASTEXITCODE -ne 0) { Write-Host 'SKIP  linux-x64 steps: no WSL distribution'; $NoLinux = $true } }
if (-not $NoLinux) {
    $drive = $tmp.Substring(0, 1).ToLower(); $rest = $tmp.Substring(2).Replace('\', '/')
    foreach ($n in 'test_codec', 'test_engine') {
        Write-Host "== $n (linux-x64 in WSL)"
        & $Daomai build "tests/$n.tg" --target=linux --path "$root\tests\select_linux" --path $root --path $NetPath -o "$tmp\${n}_linux"
        if ($LASTEXITCODE -ne 0) { $fail++ } else {
            $wroot = '/mnt/' + $root.Substring(0, 1).ToLower() + $root.Substring(2).Replace('\', '/')
            wsl -- bash -c "cd $wroot && timeout 300 /mnt/$drive$rest/${n}_linux"; if ($LASTEXITCODE -ne 0) { $fail++ }
        }
    }
    Write-Host '== namespaces (WSL, root)'
    & powershell -NoProfile -ExecutionPolicy Bypass -File "$root\tests\run_netns.ps1" -Daomai $Daomai -NetPath $NetPath; if ($LASTEXITCODE -ne 0) { $fail++ }
}
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
if ($fail -gt 0) { Write-Host "FAILED: $fail"; exit 1 }
Write-Host 'ALL PASSED'
exit 0

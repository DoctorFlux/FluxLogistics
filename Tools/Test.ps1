param([string] $Lua = 'lua', [string] $Compiler = 'luac', [switch] $Package, [string] $PackageOutput)

$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $workspace
try {
    foreach ($file in (Get-ChildItem FluxCraft, Tests -Recurse -Filter '*.lua' -File)) {
        & $Compiler -p $file.FullName
        if ($LASTEXITCODE -ne 0) { throw "Lua syntax check failed for $($file.Name)." }
    }
    $tests = Get-ChildItem Tests -Filter '*_test.lua' -File
    foreach ($test in $tests) {
        & $Lua $test.FullName
        if ($LASTEXITCODE -ne 0) { throw "Desktop test failed for $($test.Name)." }
    }
    Write-Output "$($tests.Count) FluxLogistics desktop suites passed."
    if ($Package) {
        $dist = if ($PackageOutput) { [IO.Path]::GetFullPath($PackageOutput) } else { Join-Path $workspace 'dist' }
        & (Join-Path $PSScriptRoot 'Package.ps1') -Target all -Output $dist
        foreach ($target in 'retail', 'forever', 'classic', 'anniversary', 'era') {
            & $Lua Tests/target_load_test.lua (Join-Path $dist "$target/FluxLogistics") $target
            if ($LASTEXITCODE -ne 0) { throw "Release manifest check failed for $target." }
        }
    }
} finally {
    Pop-Location
}

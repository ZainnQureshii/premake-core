# Runs one toolset case of the #2741 / PR #2838 validation, for both premake builds.
# For each action (vs2019, the one in the issue, and vs2022) and each of base and head:
# generate the project with premake, record which property holds
# the external dirs, ask MSBuild for the evaluated properties, run a real MSBuild build,
# run the program, then compare against the expected result.
param(
	[Parameter(Mandatory)] [string] $Toolset,
	[Parameter(Mandatory)] [string] $PremakeDir,
	[Parameter(Mandatory)] [string] $OutDir
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false   # a failing base build must not stop the script
$testRoot = Split-Path -Parent $PSCommandPath
New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
$PremakeDir = (Resolve-Path $PremakeDir).Path

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$msbuild = & $vswhere -latest -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' | Select-Object -First 1
"MSBuild: $msbuild"
& $msbuild -version -nologo
""
"INCLUDE in the job environment: '$env:INCLUDE'"
"EXTERNAL_INCLUDE in the job environment: '$env:EXTERNAL_INCLUDE'"

$legacy = $Toolset -like 'v141*'
$rows = @()
$problems = @()

foreach ($action in 'vs2019', 'vs2022') {
foreach ($rev in 'base', 'head') {
	$case = "$action-$rev"
	"`n==================== $action / $rev / $Toolset ===================="
	$work = Join-Path $env:RUNNER_TEMP "case-$case-$Toolset"
	if (Test-Path $work) { Remove-Item -Recurse -Force $work }
	Copy-Item -Recurse $testRoot $work

	$premake = Join-Path $PremakeDir "premake5-$rev\premake5.exe"
	if (-not (Test-Path $premake)) { throw "missing $premake" }

	Push-Location $work
	try {
		$env:PM_TOOLSET = $Toolset
		& $premake --file=premake5.lua $action 2>&1 | Tee-Object -FilePath "$OutDir\$case-premake.log"
		if ($LASTEXITCODE -ne 0) { throw "premake ($case) exited $LASTEXITCODE" }

		$proj = Join-Path $work 'build\App.vcxproj'
		Copy-Item $proj "$OutDir\$case-App.vcxproj"
		$xml = Get-Content -Raw $proj

		"--- .vcxproj lines (toolset and include properties):"
		Select-String -Path $proj -Pattern '<PlatformToolset>|<IncludePath>|<ExternalIncludePath>' |
			ForEach-Object { "  line $($_.LineNumber): $($_.Line.Trim())" }

		$hit = [regex]::Matches($xml, '<(ExternalIncludePath|IncludePath)>([^<]*)</') |
			Where-Object { $_.Groups[2].Value -match '\\ext' } | Select-Object -First 1
		$prop = if ($hit) { $hit.Groups[1].Value } else { 'none' }

		$cfg = [regex]::Match($xml, 'ProjectConfiguration Include="([^|"]+)\|([^"]+)"')
		$configuration = $cfg.Groups[1].Value
		$platform = $cfg.Groups[2].Value
		"--- configuration: $configuration|$platform"

		"--- MSBuild evaluated properties:"
		& $msbuild $proj -nologo "-p:Configuration=$configuration" "-p:Platform=$platform" `
			-getProperty:PlatformToolset -getProperty:VCToolsVersion `
			-getProperty:IncludePath -getProperty:ExternalIncludePath 2>&1 |
			Tee-Object -FilePath "$OutDir\$case-properties.json"

		"--- MSBuild build:"
		& $msbuild $proj -nologo -t:Build "-p:Configuration=$configuration" "-p:Platform=$platform" -v:n `
			"-flp:LogFile=$OutDir\$case-build.log;Verbosity=detailed" > "$OutDir\$case-build-console.log" 2>&1
		$buildExit = $LASTEXITCODE
		$built = $buildExit -eq 0
		$c1083 = [bool](Select-String -Path "$OutDir\$case-build.log" -Pattern 'C1083' -Quiet)
		"msbuild exit code: $buildExit"
		"compiler command line(s):"
		Select-String -Path "$OutDir\$case-build.log" -Pattern '\bCL\.exe\b.*\.cpp' |
			Select-Object -First 2 | ForEach-Object { "  $($_.Line.Trim())" }
		"environment set for the compiler (INCLUDE / EXTERNAL_INCLUDE):"
		Select-String -Path "$OutDir\$case-build.log" -Pattern 'EXTERNAL_INCLUDE|\bINCLUDE=|Name=INCLUDE\b|/external:' |
			Select-Object -First 8 | ForEach-Object { "  $($_.Line.Trim())" }
		"error lines:"
		Select-String -Path "$OutDir\$case-build-console.log" -Pattern ': error ' |
			Select-Object -First 5 | ForEach-Object { "  $($_.Line.Trim())" }

		$runOut = ''
		if ($built) {
			$exe = Join-Path $work 'build\bin\App.exe'
			$runOut = (& $exe) -join ' '
			"program output: $runOut (exit $LASTEXITCODE)"
			if ($LASTEXITCODE -ne 0) { $built = $false; $problems += "$case/${Toolset}: program ran but returned $LASTEXITCODE" }
		}
	}
	finally {
		Pop-Location
	}

	# Expected results.
	$expectProp = if ($legacy -and $rev -eq 'head') { 'IncludePath' } else { 'ExternalIncludePath' }
	if ($prop -ne $expectProp) { $problems += "$case/${Toolset}: wrote $prop, expected $expectProp" }

	$verdict = ''
	if ($rev -eq 'head' -or -not $legacy) {
		$verdict = if ($built) { 'builds (expected)' } else { 'BUILD FAILED (unexpected)' }
		if (-not $built) { $problems += "$case/${Toolset}: build failed" }
	}
	else {
		if (-not $built -and $c1083) { $verdict = 'issue reproduced: header not found (C1083)' }
		elseif ($built) { $verdict = 'ISSUE NOT REPRODUCED: base also builds' }
		else { $verdict = 'INCONCLUSIVE: base failed for another reason'; $problems += "$case/${Toolset}: failed without C1083, see $case-build-console.log" }
	}

	$line = "RESULT action=$action toolset=$Toolset rev=$rev property=$prop msbuild_exit=$buildExit c1083=$c1083 verdict=$verdict"
	$line
	$rows += [pscustomobject]@{ Action = $action; Toolset = $Toolset; Rev = $rev; Property = $prop; MsbuildExit = $buildExit; C1083 = $c1083; Output = $runOut; Verdict = $verdict }
}
}

$md = @("## #2741 validation: toolset $Toolset", '', '| action | rev | property written | msbuild exit | C1083 | program output | verdict |', '|---|---|---|---|---|---|---|')
foreach ($r in $rows) { $md += "| $($r.Action) | $($r.Rev) | $($r.Property) | $($r.MsbuildExit) | $($r.C1083) | $($r.Output) | $($r.Verdict) |" }
if ($problems.Count) { $md += ''; $md += '**Problems:**'; $problems | ForEach-Object { $md += "- $_" } }
$md -join "`n" | Set-Content "$OutDir\summary.md"
if ($env:GITHUB_STEP_SUMMARY) { $md -join "`n" | Add-Content $env:GITHUB_STEP_SUMMARY }
"`n" + ($md -join "`n")

if ($problems.Count) { throw "$($problems.Count) problem(s); see above" }
exit 0

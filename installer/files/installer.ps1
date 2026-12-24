# Installer / uninstaller for the over the hill wheel mod and the cockpit mod.
# Started by Install.bat / Uninstall.bat (Windows PowerShell 5.1). All user communication is pop-ups.
# The same script ships in every zip (wheel only, cockpit only, both): it offers the parts that are in its
# zip (files\OthWheel.Melon.dll = wheel mod, files\cockpit\ = cockpit view) and keeps what an earlier install
# put there. Uninstall works on what is installed, whatever zip it comes from, and asks which mods to remove.
#
# Mod loader choice (only one loader per game folder works):
#   no loader yet        -> install MelonLoader (most over the hill mods use it) + our DLLs in Mods\
#   MelonLoader present  -> only add our DLLs to Mods\ (offer an update if it's older than 0.7)
#   BepInEx present      -> BepInEx builds in BepInEx\plugins\ (as before)
#   both present         -> stop: they don't work together
# Cockpit models: MelonLoader UserData\OthCockpit\models\, BepInEx BepInEx\plugins\OthCockpit\models\.
param(
    [switch]$Uninstall,
    [string]$GamePath = ""
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
[System.Windows.Forms.Application]::EnableVisualStyles()

$FilesDir = $PSScriptRoot
$PackageDir = Split-Path $FilesDir -Parent
$GameExe = 'over the hill.exe'
$BepDll = 'OthWheel.dll'
$MelonDll = 'OthWheel.Melon.dll'
$PluginCfg = 'jonkomonk.oth.wheel.cfg'
$CockpitFiles = Join-Path $FilesDir 'cockpit'
# What this zip contains.
$HasWheel = Test-Path (Join-Path $FilesDir $MelonDll)
$HasCockpit = Test-Path (Join-Path $CockpitFiles 'models')
$PackageName = 'OTH mods'
$packageTxt = Join-Path $FilesDir 'package.txt'
if (Test-Path $packageTxt) { $PackageName = (Get-Content $packageTxt -Raw).Trim() }
$Title = "over the hill - $PackageName"
$CockpitBepDll = 'OthCockpit.dll'
$CockpitMelonDll = 'OthCockpit.Melon.dll'
$CockpitCfg = 'jonkomonk.oth.cockpit.cfg'
$PresetId = 'b7d3c2e8-4f1a-4c9e-9a51-0e7f3d2a6c41'   # fixed, so reinstalling replaces the same Pit House preset
# Files and folders BepInEx puts next to the game exe.
$BepItems = @('BepInEx', 'dotnet', 'winhttp.dll', 'doorstop_config.ini', '.doorstop_version', 'changelog.txt')
# Files and folders MelonLoader puts (or creates on first start) next to the game exe.
$MelonItems = @('MelonLoader', 'version.dll', 'Mods', 'Plugins', 'UserData', 'UserLibs')
$MelonTested = [version]'0.7.3'
$MelonMinimum = [version]'0.7.0'
# The mod loaders aren't in our zips (Nexus quarantines zips with executables or archives inside): the
# tested builds are downloaded from their official sites and must match these SHA-256 hashes exactly.
$Loaders = @{
    MelonLoader = @{
        Name = 'MelonLoader 0.7.3'; File = 'MelonLoader.x64-0.7.3.zip'; Pattern = 'MelonLoader*.zip'
        Url = 'https://github.com/LavaGang/MelonLoader/releases/download/v0.7.3/MelonLoader.x64.zip'
        Sha256 = '5B2B2F3D1CD42B59EC886C5BDC2663EDAE87A0097A4F4A8F58C0965A99DDA416'
    }
    BepInEx = @{
        Name = 'BepInEx 6.0.0-be.789'; File = 'BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.789.zip'; Pattern = 'BepInEx-*.zip'
        Url = 'https://builds.bepinex.dev/projects/bepinex_be/789/BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.789%2B6cea286.zip'
        Sha256 = '29519614D0121A3EEFC9DF6D61436F0C09A2C5F85B0A7D92559A135CE3055EB1'
    }
}

$script:OldCopies = @()   # other copies of our mods removed during an install (listed in the last pop-up)

# A hidden owner window keeps every pop-up in front of other windows.
$Owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false; Opacity = 0 }
$Owner.Show(); $Owner.Hide()

function Show-Message([string]$text, [string]$icon = 'Information', [string]$buttons = 'OK') {
    return [System.Windows.Forms.MessageBox]::Show($Owner, $text, $Title, $buttons, $icon).ToString()
}
function Fail([string]$text) {
    Show-Message "$text`n`nNothing more was changed." 'Error' | Out-Null
    exit 1
}

# --- finding the game ---------------------------------------------------------------------------

function Get-SteamLibraries {
    $roots = @()
    foreach ($k in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam')) {
        try {
            $p = Get-ItemProperty -Path $k -ErrorAction Stop
            if ($p.SteamPath) { $roots += $p.SteamPath }
            if ($p.InstallPath) { $roots += $p.InstallPath }
        } catch {}
    }
    $roots += "${env:ProgramFiles(x86)}\Steam"
    $libs = @()
    foreach ($r in $roots) {
        $r = $r -replace '/', '\'
        $libs += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) {
                $libs += ($m.Groups[1].Value -replace '\\\\', '\')
            }
        }
    }
    return $libs | Select-Object -Unique
}

function Find-Game {
    if ($GamePath -and (Test-Path (Join-Path $GamePath $GameExe))) { return $GamePath }
    foreach ($lib in Get-SteamLibraries) {
        $p = Join-Path $lib 'steamapps\common\over the hill'
        if (Test-Path (Join-Path $p $GameExe)) { return $p }
    }
    Show-Message "The game folder could not be found automatically.`n`nIn the next window, select the folder that contains '$GameExe'.`n(Steam: right-click the game > Manage > Browse local files shows it.)" | Out-Null
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog -Property @{ Description = "Select the 'over the hill' game folder (the one with $GameExe)" }
    if ($dlg.ShowDialog($Owner) -ne 'OK') { Fail 'No game folder selected.' }
    if (-not (Test-Path (Join-Path $dlg.SelectedPath $GameExe))) { Fail "'$GameExe' is not in that folder." }
    return $dlg.SelectedPath
}

function Wait-GameClosed {
    while (Get-Process -Name 'over the hill' -ErrorAction SilentlyContinue) {
        $r = Show-Message "over the hill is still running.`n`nClose the game completely, then click Retry." 'Warning' 'RetryCancel'
        if ($r -ne 'Retry') { Fail 'Cancelled.' }
    }
}

# Steam game folders are usually writable; if not, start again with administrator rights.
function Ensure-WriteAccess([string]$game) {
    $probe = Join-Path $game 'oth-wheelmod-write-test.tmp'
    try { Set-Content -Path $probe -Value 'x' -ErrorAction Stop; Remove-Item $probe -Force; return } catch {}
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($isAdmin) { Fail "Can't write to the game folder:`n$game" }
    Show-Message "Windows needs administrator permission to change the game folder.`nClick Yes in the next window." | Out-Null
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-GamePath', "`"$game`"")
    if ($Uninstall) { $argList += '-Uninstall' }
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList $argList } catch { Fail 'Administrator permission was not given.' }
    exit 0
}

# Downloaded files are marked "from the internet"; clear that so nothing gets blocked.
function Unblock-Items([string]$game, [string[]]$items) {
    foreach ($item in $items) {
        $p = Join-Path $game $item
        if (-not (Test-Path $p)) { continue }
        if ((Get-Item $p -Force) -is [IO.FileInfo]) { Unblock-File $p -ErrorAction SilentlyContinue }
        else { Get-ChildItem -Path $p -Recurse -Force -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue }
    }
}

function Get-PitHousePresetDir {
    $docs = [Environment]::GetFolderPath('MyDocuments')
    $dir = Join-Path $docs 'MOZA Pit House\Presets\Motor'
    if (Test-Path $dir) { return $dir }
    return $null
}

function Wait-PitHouseClosed([string]$why) {
    while (Get-Process -Name 'MOZA Pit House' -ErrorAction SilentlyContinue) {
        $r = Show-Message "MOZA Pit House is running.`n`n$why`n`nClose Pit House completely (also from the system tray next to the clock), then click Retry.`nClick Cancel to skip this step." 'Warning' 'RetryCancel'
        if ($r -ne 'Retry') { return $false }
    }
    return $true
}

# --- mod loaders ----------------------------------------------------------------------------------

function Test-BepInEx([string]$game) { return Test-Path (Join-Path $game 'BepInEx\core') }
function Test-MelonLoader([string]$game) { return (Test-Path (Join-Path $game 'MelonLoader')) -and (Test-Path (Join-Path $game 'version.dll')) }

function Get-MelonVersion([string]$game) {
    foreach ($rel in 'MelonLoader\net6\MelonLoader.dll', 'MelonLoader\MelonLoader.dll') {
        $dll = Join-Path $game $rel
        if (-not (Test-Path $dll)) { continue }
        $v = [Diagnostics.FileVersionInfo]::GetVersionInfo($dll).FileVersion
        $m = [regex]::Match([string]$v, '\d+\.\d+\.\d+')
        if ($m.Success) { return [version]$m.Value }
    }
    return $null
}

function Test-DotNet6 {
    return [bool](Get-ChildItem -Path (Join-Path $env:ProgramFiles 'dotnet\shared\Microsoft.NETCore.App') -Directory -Filter '6.*' -ErrorAction SilentlyContinue)
}

# Simple key: value lines, e.g. "MelonLoader installed by this installer: True".
function Read-InstallLog([string]$path) {
    $values = @{}
    if (Test-Path $path) {
        foreach ($line in Get-Content $path) {
            $i = $line.IndexOf(': ')
            if ($i -gt 0) { $values[$line.Substring(0, $i)] = $line.Substring($i + 2) }
        }
    }
    return $values
}

# --- the game's hidden DirectInput setting -------------------------------------------------------
# The game only lets its DirectInput (wheel) code run when DIRECT_INPUT_DEVICES_SUPPORT_ENABLED is
# true in its settings file; normally only the developers' console switches it on. The mod was
# tested with it on. Changing it from inside the game crashed it, so it is written here, with the
# game closed.
# File format: int32 count, then per entry: string key (7-bit length prefix), int32 length,
# .NET BinaryFormatter blob of the value. A boxed Boolean blob ends with <value byte> 0x0B.
$DirectInputKey = 'DIRECT_INPUT_DEVICES_SUPPORT_ENABLED'

function Get-GameSettingsFile {
    return Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\over the hill\Settings\settings'
}

function Test-BoolBlob([byte[]]$data, [int]$start, [int]$len) {
    if ($len -lt 20 -or $data[$start + $len - 1] -ne 0x0B -or $data[$start + $len - 2] -gt 1) { return $false }
    $text = [Text.Encoding]::ASCII.GetString($data, $start, $len)
    return $text.Contains('System.Boolean')
}

# Returns 'enabled', 'already', 'missing' (no settings file yet) or 'unknown' (format not recognised; nothing written).
function Enable-GameDirectInput {
    $file = Get-GameSettingsFile
    if (-not (Test-Path $file)) { return 'missing' }
    $data = [IO.File]::ReadAllBytes($file)
    $ms = New-Object IO.MemoryStream(, $data)
    $reader = New-Object IO.BinaryReader($ms)
    $template = $null
    $valueAt = -1
    try {
        $count = $reader.ReadInt32()
        if ($count -lt 1 -or $count -gt 10000) { return 'unknown' }
        for ($i = 0; $i -lt $count; $i++) {
            $key = $reader.ReadString()
            $len = $reader.ReadInt32()
            $start = [int]$ms.Position
            if ($len -lt 0 -or $start + $len -gt $data.Length) { return 'unknown' }
            $ms.Position += $len
            $isBool = Test-BoolBlob $data $start $len
            if ($key -eq $DirectInputKey) {
                if (-not $isBool) { return 'unknown' }
                $valueAt = $start + $len - 2
            } elseif ($isBool -and -not $template) {
                $template = [byte[]]$data[$start..($start + $len - 1)]
            }
        }
        if ($ms.Position -ne $data.Length) { return 'unknown' }
    } catch { return 'unknown' } finally { $reader.Dispose() }

    if ($valueAt -ge 0 -and $data[$valueAt] -eq 1) { return 'already' }
    if ($valueAt -lt 0 -and -not $template) { return 'unknown' }

    $backup = "$file.before-wheelmod"
    if (-not (Test-Path $backup)) { Copy-Item $file $backup }
    if ($valueAt -ge 0) {
        $data[$valueAt] = 1
        [IO.File]::WriteAllBytes($file, $data)
    } else {
        # Add the entry, using another Boolean setting's blob as the template.
        $template[$template.Length - 2] = 1
        $out = New-Object IO.MemoryStream
        $writer = New-Object IO.BinaryWriter($out)
        $writer.Write([int]($count + 1))
        $writer.Write($data, 4, $data.Length - 4)
        $writer.Write([string]$DirectInputKey)
        $writer.Write([int]$template.Length)
        $writer.Write($template)
        $writer.Flush()
        [IO.File]::WriteAllBytes($file, $out.ToArray())
        $writer.Dispose()
    }
    return 'enabled'
}

# --- install --------------------------------------------------------------------------------------

# Path of the loader's zip: one in the files folder (older packages, or downloaded by hand for a PC
# without internet) or the official download, cached in %TEMP%.
function Get-LoaderZip([string]$kind) {
    $l = $Loaders[$kind]
    $local = Get-ChildItem -Path $FilesDir -Filter $l.Pattern -File | Select-Object -First 1
    if ($local) { return $local.FullName }
    $zip = Join-Path $env:TEMP $l.File
    if ((Test-Path $zip) -and (Get-FileHash $zip -Algorithm SHA256).Hash -eq $l.Sha256) { return $zip }
    $manual = "You can also download it yourself:`n$($l.Url)`nPut that zip in the installer's ""files"" folder and run the installer again."
    Write-Host "Downloading $($l.Name) from $(([uri]$l.Url).Host) ..."
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'   # the progress bar makes Invoke-WebRequest very slow
        Invoke-WebRequest -Uri $l.Url -OutFile $zip -UseBasicParsing
    } catch {
        Fail "Downloading the mod loader ($($l.Name)) failed. Is this PC online?`n$($_.Exception.Message)`n`n$manual"
    }
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $l.Sha256) {
        Remove-Item $zip -Force
        Fail "The downloaded $($l.Name) isn't the expected file, so it wasn't used.`n`n$manual"
    }
    return $zip
}

function Install-ForBepInEx([string]$game, [bool]$wheel) {
    $loaderZip = Get-LoaderZip 'BepInEx'
    # Update BepInEx to the tested build. Existing plugins and settings of other mods are kept.
    try { Expand-Archive -Path $loaderZip -DestinationPath $game -Force } catch { Fail "Copying the mod loader failed:`n$($_.Exception.Message)" }

    $config = Join-Path $game 'BepInEx\config'
    $plugins = Join-Path $game 'BepInEx\plugins'
    New-Item -ItemType Directory -Force -Path $config, $plugins | Out-Null
    $bepCfg = Join-Path $config 'BepInEx.cfg'
    if ((Test-Path $bepCfg) -and -not (Test-Path "$bepCfg.before-wheelmod")) { Copy-Item $bepCfg "$bepCfg.before-wheelmod" }
    # Console window off: it breaks wheel detection. Unity log listening off: crashes on Unity 6.
    Copy-Item (Join-Path $FilesDir 'BepInEx.cfg') $bepCfg -Force
    if ($wheel) {
        Copy-Item (Join-Path $FilesDir $BepDll) (Join-Path $plugins $BepDll) -Force
        $script:OldCopies += @(Remove-OtherCopies $game 'OthWheel' (Join-Path $plugins $BepDll))
        # Older versions used a different plugin id: keep the player's settings under the current name.
        $cfgPath = Join-Path $config $PluginCfg
        foreach ($old in @(Get-ChildItem -Path $config -File | Where-Object { $_.Name -like '*.oth.wheel.cfg' -and $_.Name -ne $PluginCfg })) {
            if (Test-Path $cfgPath) { Remove-Item $old.FullName -Force } else { Move-Item $old.FullName $cfgPath }
        }
    }
    Unblock-Items $game $BepItems
    return @{
        Log = Join-Path $game 'BepInEx\OthWheel-install.txt'
        Lines = @("Mod loader: BepInEx")
        FirstStart = "The FIRST start takes 1-2 minutes before anything happens (the mod loader prepares itself; it needs internet once). It is NOT stuck, don't close it."
    }
}

function Install-ForMelonLoader([string]$game, [bool]$hadLoader, [bool]$wheel) {
    $log = Join-Path $game 'UserData\OthWheel-install.txt'
    $before = Read-InstallLog $log
    $installedByUs = ($before['MelonLoader installed by this installer'] -eq 'True') -or -not $hadLoader

    if ($hadLoader) {
        $v = Get-MelonVersion $game
        if ($v -and $v -lt $MelonMinimum) {
            $r = Show-Message ("MelonLoader $v is installed, but the wheel mod needs version $MelonMinimum or newer (tested with $MelonTested).`n`n" +
                "Update MelonLoader to $MelonTested now? Your other mods and their settings are kept.") 'Question' 'YesNo'
            if ($r -ne 'Yes') { Fail 'MelonLoader is too old for the wheel mod.' }
            $loaderZip = Get-LoaderZip 'MelonLoader'
            try { Expand-Archive -Path $loaderZip -DestinationPath $game -Force } catch { Fail "Updating MelonLoader failed:`n$($_.Exception.Message)" }
        }
    } else {
        $loaderZip = Get-LoaderZip 'MelonLoader'
        try { Expand-Archive -Path $loaderZip -DestinationPath $game -Force } catch { Fail "Copying the mod loader failed:`n$($_.Exception.Message)" }
    }

    $mods = Join-Path $game 'Mods'
    New-Item -ItemType Directory -Force -Path $mods, (Join-Path $game 'UserData') | Out-Null

    # Another wheel mod fights over the same wheel: offer to park it (not delete it).
    $moved = $before['TrailWheel moved to']
    $trail = Join-Path $mods 'TrailWheel.dll'
    if ($wheel -and (Test-Path $trail)) {
        $r = Show-Message ("Another wheel mod is installed: TrailWheel.`n`nTwo wheel mods at the same time fight over the wheel (steering and force feedback).`n`n" +
            "Move TrailWheel to the folder Mods\disabled\ ? It isn't deleted: move it back any time to use it again.") 'Question' 'YesNo'
        if ($r -eq 'Yes') {
            $disabled = Join-Path $mods 'disabled'
            New-Item -ItemType Directory -Force -Path $disabled | Out-Null
            Move-Item $trail (Join-Path $disabled 'TrailWheel.dll') -Force
            $moved = 'Mods\disabled\TrailWheel.dll'
        }
    }

    if ($wheel) {
        Copy-Item (Join-Path $FilesDir $MelonDll) (Join-Path $mods $MelonDll) -Force
        $script:OldCopies += @(Remove-OtherCopies $game 'OthWheel' (Join-Path $mods $MelonDll))
    }
    Unblock-Items $game $MelonItems

    $firstStart = "The FIRST start takes 1-2 minutes before anything happens (MelonLoader prepares the game; it needs internet once). A black text window opens next to the game: that's MelonLoader's log, it's normal. The game is NOT stuck, don't close it."
    if (-not (Test-DotNet6)) {
        $firstStart += "`n     MelonLoader needs Microsoft .NET 6, which isn't on this PC yet: on the first start it downloads and installs it by itself. If Windows asks for permission, click Yes."
    }
    $lines = @("Mod loader: MelonLoader", "MelonLoader installed by this installer: $installedByUs", "MelonLoader version: $(Get-MelonVersion $game)")
    if ($moved) { $lines += "TrailWheel moved to: $moved" }
    return @{ Log = $log; Lines = $lines; FirstStart = $firstStart }
}

# The cockpit mod's DLL and one model per car that has a cockpit. Returns the number of cars.
function Install-Cockpit([string]$game, [bool]$bep) {
    if ($bep) {
        $plugins = Join-Path $game 'BepInEx\plugins'
        $dll = Join-Path $plugins $CockpitBepDll
        $models = Join-Path $plugins 'OthCockpit\models'
    } else {
        $dll = Join-Path $game "Mods\$CockpitMelonDll"
        $models = Join-Path $game 'UserData\OthCockpit\models'
    }
    Copy-Item (Join-Path $CockpitFiles (Split-Path $dll -Leaf)) $dll -Force
    $script:OldCopies += @(Remove-OtherCopies $game 'OthCockpit' $dll)
    New-Item -ItemType Directory -Force -Path $models | Out-Null
    # Replace the models completely, so an update never leaves an old car's cockpit behind.
    Get-ChildItem -Path $models -Filter 'Car_*.glb' -File -ErrorAction SilentlyContinue | Remove-Item -Force
    $cars = @(Get-ChildItem -Path (Join-Path $CockpitFiles 'models') -Filter 'Car_*.glb' -File)
    $cars | Copy-Item -Destination $models -Force
    Unblock-Items (Split-Path $models -Parent) @('models')
    return $cars.Count
}

function Get-PartVersion([string]$file) {
    if (Test-Path $file) { return (Get-Content $file -Raw).Trim() }
    return '?'
}

# What an earlier install put there, so running Install.bat again is an update: which of our mods load now
# (their DLLs, wherever they are) and their versions from the install log (none for a manual install).
function Get-Installed([string]$game) {
    $logPath = if (Test-BepInEx $game) { Join-Path $game 'BepInEx\OthWheel-install.txt' } else { Join-Path $game 'UserData\OthWheel-install.txt' }
    $log = Read-InstallLog $logPath
    $wheelOn = @(Find-ModCopies $game 'OthWheel').Count -gt 0
    $cockpitOn = @(Find-ModCopies $game 'OthCockpit').Count -gt 0
    $wv = if ($wheelOn -and $log['Wheel mod installed'] -ne 'False') { $log['Wheel mod version'] } else { $null }
    $cv = if ($cockpitOn -and $log['Cockpit installed'] -eq 'True') { $log['Cockpit version'] } else { $null }
    return @{ Wheel = $wheelOn; WheelVersion = $wv; Cockpit = $cockpitOn; CockpitVersion = $cv }
}

function Format-Update([string]$name, [string]$old, [string]$new) {
    if (-not $old -or $old -eq '?') { return "$name (installed version) -> $new" }
    if ($old -eq $new) { return "$name $new again" }
    return "$name $old -> $new"
}

function Install-Mod {
    if (-not $HasWheel -and -not $HasCockpit) { Fail 'This installer folder contains no mod files. Extract the whole zip again.' }
    $wheelVersion = Get-PartVersion (Join-Path $FilesDir 'version.txt')
    $cockpitVersion = Get-PartVersion (Join-Path $CockpitFiles 'version.txt')
    $both = $HasWheel -and $HasCockpit

    # Found first, so a re-run can say what it updates.
    $game = Find-Game
    Wait-GameClosed
    $inst = Get-Installed $game
    $upd = @()
    if ($HasWheel -and $inst.Wheel) { $upd += Format-Update 'wheel' $inst.WheelVersion $wheelVersion }
    if ($HasCockpit -and $inst.Cockpit) { $upd += Format-Update 'cockpit' $inst.CockpitVersion $cockpitVersion }
    $isUpdate = $upd.Count -gt 0

    $intro = if ($both) { "This installs mods for over the hill. You choose the parts in the next two questions:`n`n" } else { "This installs a mod for over the hill:`n`n" }
    if ($HasWheel) {
        $intro += "WHEEL MOD $wheelVersion (for steering wheels)`n" +
            "  - steering wheel, pedals (clutch too), H-shifter and wheel buttons`n" +
            "  - force feedback calculated from the car's tyres`n" +
            "  - Moza R3 works right away; other wheels are set up with an in-game wizard`n`n"
    }
    if ($HasCockpit) {
        $intro += "COCKPIT VIEW $cockpitVersion (for everyone: keyboard, controller or wheel)`n" +
            "  - first-person view from the driver's seat with an interior`n" +
            "  - working dials, warning lights, steering wheel, pedals and levers`n" +
            "  - early version: all cars have a cockpit, many still with rough spots`n`n"
    }
    if ($isUpdate) {
        # Re-run over an earlier install: the installed parts are updated without asking again.
        $intro = "Updating: $($upd -join ', ').`nYour settings and wheel setups are kept.`n`n"
        if ($HasWheel -and -not $inst.Wheel) { $intro += "This zip also has the WHEEL MOD, which isn't installed: the next question asks whether to add it.`n`n" }
        if ($HasCockpit -and -not $inst.Cockpit) { $intro += "This zip also has the COCKPIT VIEW, which isn't installed: the next question asks whether to add it.`n`n" }
        $r = Show-Message ($intro + "Continue?") 'Question' 'YesNo'
    } else {
        $r = Show-Message ($intro +
            "It uses a mod loader: MelonLoader (installed if the game has no mod loader yet), or BepInEx if you already use that. " +
            "No original game files are changed, and Uninstall.bat removes everything again.`n`n" +
            "Continue?") 'Question' 'YesNo'
    }
    if ($r -ne 'Yes') { exit 0 }
    $wheel = $HasWheel
    $cockpit = $HasCockpit
    if ($both) {
        $also = if ($isUpdate) { 'Also install' } else { 'Install' }
        $wheel = if ($isUpdate -and $inst.Wheel) { $true } else {
            (Show-Message "$also the WHEEL MOD?`n`n(Yes if you play with a steering wheel. No for keyboard / controller only.)" 'Question' 'YesNo') -eq 'Yes' }
        $cockpit = if ($isUpdate -and $inst.Cockpit) { $true } else {
            (Show-Message "$also the COCKPIT VIEW?`n`n(First-person view from the driver's seat.)" 'Question' 'YesNo') -eq 'Yes' }
        if (-not $wheel -and -not $cockpit) { Show-Message 'Nothing selected, so nothing was installed.' | Out-Null; exit 0 }
    }
    Wait-GameClosed

    $hasBep = Test-BepInEx $game
    $hasMelon = Test-MelonLoader $game
    if ($hasBep -and $hasMelon) {
        Fail ("Both mod loaders are installed in the game folder: MelonLoader and BepInEx. They don't work together, so the game can't run mods like this.`n`n" +
            "Remove one of them (with the uninstaller of the mod that installed it, or by hand), then run Install.bat again.`n`nGame folder:`n$game")
    }
    Ensure-WriteAccess $game

    if ($hasBep) { $result = Install-ForBepInEx $game $wheel }
    else { $result = Install-ForMelonLoader $game $hasMelon $wheel }
    $cars = if ($cockpit) { Install-Cockpit $game $hasBep } else { 0 }

    # Since the game's Winter Update (December 2026) that setting no longer exists in the game, so it is left alone.
    $diResult = 'not needed (the game no longer has this setting)'
    # Keep what an earlier install put there (e.g. the wheel mod when only the cockpit is added now).
    $before = Read-InstallLog $result.Log
    $wheelInstalled = $wheel -or ($before['Wheel mod installed'] -eq 'True') -or ($before.Count -gt 0 -and -not $before.ContainsKey('Wheel mod installed'))
    $cockpitInstalled = $cockpit -or ($before['Cockpit installed'] -eq 'True')
    $lines = @("$PackageName installed $(Get-Date -Format 'yyyy-MM-dd HH:mm')") + $result.Lines + @(
        "Wheel mod installed: $wheelInstalled",
        "Wheel mod version: $(if ($wheel) { $wheelVersion } else { $before['Wheel mod version'] })",
        "Cockpit installed: $cockpitInstalled",
        "Cockpit version: $(if ($cockpit) { $cockpitVersion } else { $before['Cockpit version'] })",
        "Mod loader was already installed before: $($hasBep -or $hasMelon)",
        "Game DirectInput setting: $(if ($wheel -or -not $before['Game DirectInput setting']) { $diResult } else { $before['Game DirectInput setting'] })")
    if ($isUpdate) { $lines += "Updated: $($upd -join ', ')" }
    Set-Content -Path $result.Log -Value $lines
    if ($diResult -eq 'missing') {
        Show-Message ("The game's settings file doesn't exist yet (the game was never started on this PC).`n`n" +
            "Start the game once until the main menu, close it, and run Install.bat again. That's needed only once.") 'Warning' | Out-Null
    } elseif ($diResult -eq 'unknown') {
        Show-Message ("The game's settings file has a format the installer doesn't know (game update?), so one setting couldn't be switched on.`n`n" +
            "The mod is installed, but the wheel may not work fully. Check the README (Problems).") 'Warning' | Out-Null
    }

    # Moza Pit House profile, only for Moza owners (Pit House installed).
    $presetSrc = Get-ChildItem -Path (Join-Path $PackageDir 'Moza Pit House profile') -Filter '*.mzpreset' -ErrorAction SilentlyContinue | Select-Object -First 1
    $presetDir = Get-PitHousePresetDir
    $presetNote = ''
    if ($wheel -and $presetSrc -and $presetDir) {
        if (Wait-PitHouseClosed 'It has to be closed so it can pick up the new wheel profile.') {
            Copy-Item $presetSrc.FullName (Join-Path $presetDir "$PresetId.mzpreset") -Force
            $presetNote = "Moza: Pit House profile installed: 'R3 - over the hill (wheel mod)'. Select it in Pit House (wheelbase presets) before playing.`n`n"
        } else {
            $presetNote = "Moza: Pit House profile skipped. Run Install.bat again later with Pit House closed, or import it by hand from the 'Moza Pit House profile' folder.`n`n"
        }
    }

    $loaderName = if ($hasBep) { 'BepInEx' } else { 'MelonLoader' }
    $oldNote = ''
    if ($script:OldCopies.Count -gt 0) { $oldNote = "Removed older copies (only one copy of a mod may load):`n  " + ($script:OldCopies -join "`n  ") + "`n`n" }
    $parts = @()
    if ($wheel) { $parts += 'wheel mod' }
    if ($cockpit) { $parts += "cockpit view ($cars car$(if ($cars -ne 1) { 's' }))" }
    $list = @()
    if ($wheel) { $list += "Plug in the wheel and start its driver software (Moza Pit House, Logitech G HUB, ...)." }
    $list += if ($isUpdate) { "Start the game from Steam as usual." } else { "Start the game from Steam. $($result.FirstStart)" }
    if ($wheel) {
        $list += "Keep the game window in front while it starts (don't alt-tab)."
        $list += "Get into the car.`n     - Moza R3: works right away.`n" +
            "     - Other wheels: the setup wizard opens by itself (about 2 minutes: turn the wheel, press the pedals, press the buttons you want).`n" +
            "     Press F3 any time for the wizard / wheel menu."
    }
    if ($cockpit) {
        $list += "Cockpit view: zoom the camera in as far as it goes, then zoom in once more (or press F6$(if ($wheel) { '; Moza: the CAM button' })). Zoom out to leave."
    }
    $steps = "FIRST START - please read:`n"
    for ($i = 0; $i -lt $list.Count; $i++) { $steps += "  $($i + 1). $($list[$i])`n" }
    $head = "Installed: $($parts -join ' + ') (mod loader: $loaderName)!`n`n"
    if ($isUpdate) {
        $head = "Updated: $($upd -join ', ').`nYour settings and wheel setups are kept.`n`n"
        $added = @()
        if ($wheel -and -not $inst.Wheel) { $added += 'wheel mod' }
        if ($cockpit -and -not $inst.Cockpit) { $added += "cockpit view ($cars car$(if ($cars -ne 1) { 's' }))" }
        if ($added.Count -gt 0) { $head += "Added: $($added -join ' + ').`n`n" } else { $steps = "Start the game from Steam as usual.`n" }
    }
    $later = if ($isUpdate) { "`nThe README has the details.`n`nOpen the README now?" } else { "`nLater starts are fast again. The README has the details.`n`nOpen the README now?" }
    Show-Message ($head + "$oldNote$presetNote" + $steps + $later) 'Information' 'YesNo' |
        ForEach-Object { if ($_ -eq 'Yes') { Start-Process notepad.exe (Join-Path $PackageDir 'README.txt') } }
}

# --- uninstall ------------------------------------------------------------------------------------

function Remove-Paths([string]$base, [string[]]$rels) {
    foreach ($rel in $rels) {
        $p = Join-Path $base $rel
        if (Test-Path $p) { Remove-Item $p -Recurse -Force }
    }
}

# Every copy of a mod's DLL ($prefix = 'OthWheel' or 'OthCockpit'), under any name ("OthWheel.Melon (2).dll",
# "OthWheel - Copy.dll") and in every folder a mod loader reads: Mods\ and Plugins\ (MelonLoader) and
# BepInEx\plugins\, all with their subfolders. A copy left behind keeps the mod running after an uninstall
# (2026-11-07: a player removed Mods\OthWheel.Melon.dll and F3 still opened the wheel menu).
function Find-ModCopies([string]$game, [string]$prefix) {
    $found = @()
    foreach ($rel in @('Mods', 'Plugins', 'BepInEx\plugins')) {
        $dir = Join-Path $game $rel
        if (Test-Path $dir) {
            $found += @(Get-ChildItem -Path $dir -Recurse -File -Filter "$prefix*.dll" -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        }
    }
    return $found
}

function Get-RelPath([string]$game, [string]$path) {
    $root = $game.TrimEnd('\') + '\'
    if ($path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $path.Substring($root.Length) }
    return $path
}

# Install: delete every other copy of a mod, so exactly one (the one just installed) is left to load.
function Remove-OtherCopies([string]$game, [string]$prefix, [string]$keep) {
    $removed = @()
    foreach ($f in @(Find-ModCopies $game $prefix)) {
        if ($f -ieq $keep) { continue }
        try { Remove-Item $f -Force; $removed += (Get-RelPath $game $f) } catch {}
    }
    return $removed
}

# $wheel / $cockpit: which mods to remove. $last: nothing of ours stays, so the install log and maybe the loader go too.
function Uninstall-BepInEx([string]$game, [bool]$wheel, [bool]$cockpit, [bool]$last) {
    $bep = Join-Path $game 'BepInEx'
    if ($wheel) {
        Remove-Paths $bep @("plugins\$BepDll", "config\$PluginCfg", 'config\OthWheel-reconnect-crashed', 'config\OthWheel')
        Get-ChildItem -Path (Join-Path $bep 'config') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.oth.wheel.cfg' } | Remove-Item -Force
    }
    if ($cockpit) { Remove-Paths $bep @("plugins\$CockpitBepDll", "config\$CockpitCfg", 'plugins\OthCockpit') }
    if (-not $last) { return }
    Remove-Paths $bep @('OthWheel-install.txt')

    $otherPlugins = @(Get-ChildItem -Path (Join-Path $bep 'plugins') -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue)
    if ($otherPlugins.Count -gt 0) {
        $r = Show-Message ("The OTH mods are removed.`n`nThe BepInEx mod loader also has other mods installed:`n  " + (($otherPlugins | Select-Object -First 5 | ForEach-Object Name) -join "`n  ") +
            "`n`nRemove BepInEx (and those mods) too?") 'Question' 'YesNo'
        if ($r -ne 'Yes') { return }
    }
    Remove-Paths $game $BepItems
}

function Uninstall-MelonLoader([string]$game, [bool]$wheel, [bool]$cockpit, [bool]$last) {
    $logPath = Join-Path $game 'UserData\OthWheel-install.txt'
    $log = Read-InstallLog $logPath
    if ($wheel) {
        Remove-Paths $game @("Mods\$MelonDll", 'UserData\OthWheel')
        # A wheel mod we parked during install: offer to bring it back.
        $parked = Join-Path $game 'Mods\disabled\TrailWheel.dll'
        if ($log['TrailWheel moved to'] -and (Test-Path $parked)) {
            $r = Show-Message "The installer moved TrailWheel (another wheel mod) to Mods\disabled\.`n`nMove it back so it works again?" 'Question' 'YesNo'
            if ($r -eq 'Yes') {
                Move-Item $parked (Join-Path $game 'Mods\TrailWheel.dll') -Force
                $dir = Join-Path $game 'Mods\disabled'
                if (-not (Get-ChildItem $dir -Force -ErrorAction SilentlyContinue)) { Remove-Item $dir -Force }
            }
        }
    }
    if ($cockpit) { Remove-Paths $game @("Mods\$CockpitMelonDll", 'UserData\OthCockpit') }
    if (-not $last) { return }
    Remove-Paths $game @('UserData\OthWheel-install.txt')

    # MelonLoader itself: only if this installer put it there.
    if ($log['MelonLoader installed by this installer'] -ne 'True') { return }
    $otherMods = @(Get-ChildItem -Path (Join-Path $game 'Mods'), (Join-Path $game 'Plugins') -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue)
    if ($otherMods.Count -gt 0) {
        $r = Show-Message ("The OTH mods are removed.`n`nMelonLoader (installed together with them) is also used by other mods:`n  " + (($otherMods | Select-Object -First 5 | ForEach-Object Name) -join "`n  ") +
            "`n`nRemove MelonLoader (and those mods) too?") 'Question' 'YesNo'
        if ($r -ne 'Yes') { return }
    }
    Remove-Paths $game $MelonItems
}

# After removing one mod while the other stays: record that in the install log.
function Update-InstallLog([string]$path, [bool]$wheelRemoved, [bool]$cockpitRemoved) {
    if (-not (Test-Path $path)) { return }
    $lines = foreach ($line in Get-Content $path) {
        if ($wheelRemoved -and $line -like 'Wheel mod installed:*') { 'Wheel mod installed: False' }
        elseif ($cockpitRemoved -and $line -like 'Cockpit installed:*') { 'Cockpit installed: False' }
        else { $line }
    }
    Set-Content -Path $path -Value $lines
}

function Uninstall-Mod {
    $game = Find-Game
    Wait-GameClosed

    # Every copy, not only the names the installer uses: renamed copies and ones in other folders load too.
    $wheelCopies = @(Find-ModCopies $game 'OthWheel')
    $cockpitCopies = @(Find-ModCopies $game 'OthCockpit')
    $bepDir = (Join-Path $game 'BepInEx') + '\'
    $bepWheel = @($wheelCopies | Where-Object { $_.StartsWith($bepDir, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
    $bepCockpit = @($cockpitCopies | Where-Object { $_.StartsWith($bepDir, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
    $melonWheel = @($wheelCopies | Where-Object { -not $_.StartsWith($bepDir, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
    $melonCockpit = @($cockpitCopies | Where-Object { -not $_.StartsWith($bepDir, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
    $bepLog = Test-Path (Join-Path $game 'BepInEx\OthWheel-install.txt')
    $melonLog = Test-Path (Join-Path $game 'UserData\OthWheel-install.txt')
    $hasWheel = $bepWheel -or $melonWheel
    $hasCockpit = $bepCockpit -or $melonCockpit
    if (-not ($hasWheel -or $hasCockpit -or $bepLog -or $melonLog)) {
        Show-Message "The OTH mods weren't found in the game folder, so nothing was removed.`n`nGame folder:`n$game" | Out-Null
        exit 0
    }

    # Which mods to remove: with both installed, ask for each.
    $wheel = $hasWheel
    $cockpit = $hasCockpit
    if ($hasWheel -and $hasCockpit) {
        $wheel = (Show-Message "Remove the WHEEL MOD (and your wheel setups)?" 'Question' 'YesNo') -eq 'Yes'
        $cockpit = (Show-Message "Remove the COCKPIT VIEW (and its settings)?" 'Question' 'YesNo') -eq 'Yes'
        if (-not $wheel -and -not $cockpit) { Show-Message 'Nothing selected, so nothing was removed.' | Out-Null; exit 0 }
    } else {
        $what = if ($hasWheel) { 'the wheel mod (and your wheel setups)' } elseif ($hasCockpit) { 'the cockpit view (and its settings)' } else { 'what is left of the OTH mods' }
        $r = Show-Message "This removes $what from over the hill.`n`nContinue?" 'Question' 'YesNo'
        if ($r -ne 'Yes') { exit 0 }
    }
    $last = ($wheel -or -not $hasWheel) -and ($cockpit -or -not $hasCockpit)
    Ensure-WriteAccess $game

    # First every copy of the chosen mods (so a renamed copy isn't mistaken for "another mod" below).
    $toRemove = @()
    if ($wheel) { $toRemove += $wheelCopies }
    if ($cockpit) { $toRemove += $cockpitCopies }
    foreach ($f in $toRemove) { try { Remove-Item $f -Force } catch {} }

    if ($bepWheel -or $bepCockpit -or $bepLog) { Uninstall-BepInEx $game $wheel $cockpit $last }
    if ($melonWheel -or $melonCockpit -or $melonLog) { Uninstall-MelonLoader $game $wheel $cockpit $last }
    if (-not $last) {
        foreach ($log in (Join-Path $game 'BepInEx\OthWheel-install.txt'), (Join-Path $game 'UserData\OthWheel-install.txt')) { Update-InstallLog $log $wheel $cockpit }
    }

    $presetNote = ''
    if ($wheel) {
        $presetDir = Get-PitHousePresetDir
        $preset = if ($presetDir) { Join-Path $presetDir "$PresetId.mzpreset" } else { $null }
        if ($preset -and (Test-Path $preset)) {
            $r = Show-Message "Also remove the Pit House profile 'R3 - over the hill (wheel mod)'?" 'Question' 'YesNo'
            if ($r -eq 'Yes' -and (Wait-PitHouseClosed 'It has to be closed to remove the profile.')) { Remove-Item $preset -Force; $presetNote = "`nThe Pit House profile was removed." }
        }
    }

    # Check: nothing of the removed mods may be left that a loader would still load.
    $left = @()
    if ($wheel) { $left += @(Find-ModCopies $game 'OthWheel') }
    if ($cockpit) { $left += @(Find-ModCopies $game 'OthCockpit') }
    if ($left.Count -gt 0) {
        Show-Message ("These files couldn't be deleted (is the game or another program still using them?):`n  " +
            (($left | ForEach-Object { Get-RelPath $game $_ }) -join "`n  ") +
            "`n`nThe mod keeps loading while they are there. Delete them by hand. Game folder:`n$game") 'Warning' | Out-Null
    }
    $usual = @("Mods\$MelonDll", "Mods\$CockpitMelonDll", "BepInEx\plugins\$BepDll", "BepInEx\plugins\$CockpitBepDll")
    $extra = @($toRemove | Where-Object { -not (Test-Path $_) } | ForEach-Object { Get-RelPath $game $_ } | Where-Object { $_ -notin $usual })
    if ($extra.Count -gt 0) { $presetNote += "`n`nAlso removed these other copies:`n  " + ($extra -join "`n  ") }

    $removed = @()
    if ($wheel) { $removed += 'wheel mod' }
    if ($cockpit) { $removed += 'cockpit view' }
    $head = if ($last) { 'Uninstalled. over the hill is back to normal.' } else {
        "Removed: $($removed -join ' + '). The $(if ($wheel) { 'cockpit view' } else { 'wheel mod' }) stays installed."
    }
    Show-Message ($head + $presetNote +
        "`n`n(If Steam ever reports problems with the game, use Steam > game > Properties > Installed Files > Verify integrity.)") | Out-Null
}


try {
    if ($Uninstall) { Uninstall-Mod } else { Install-Mod }
} catch {
    Fail "Something went wrong:`n$($_.Exception.Message)"
}

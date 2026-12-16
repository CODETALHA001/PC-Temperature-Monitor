#Requires -Version 5.1
<#
  PC Sicaklik Izleyici
  - Islemci (CPU), ekran karti (GPU), SSD ve HDD sicakliklarini gosterir
  - Uyari esigini (varsayilan 60 C) gecince bildirim verir
  - Kritik esigi (varsayilan 72 C) arka arkaya 3 okumada gecerse bilgisayari 30 sn icinde kapatir (iptal edilebilir)
  - Hicbir veri internete gonderilmez.
#>
param([switch]$Gizli)

$ErrorActionPreference = 'SilentlyContinue'
$Root = Split-Path -Parent $PSCommandPath
$ConfigFile = Join-Path $Root 'ayarlar.json'
$LogFile = Join-Path $Root 'sicaklik-log.csv'
$ErrLog = Join-Path $Root 'hata.log'

# ---------- Yonetici izni ----------
$wid = [Security.Principal.WindowsIdentity]::GetCurrent()
$prn = New-Object Security.Principal.WindowsPrincipal($wid)
if (-not $prn.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $a = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    if ($Gizli) { $a += ' -Gizli' }
    Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList $a
    exit
}

# ---------- Tek kopya ----------
$script:mutex = New-Object System.Threading.Mutex($false, 'Global\PCSicaklikIzleyici')
if (-not $script:mutex.WaitOne(0)) { exit }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------- Ayarlar ----------
$script:Cfg = [pscustomobject]@{ Uyari = 60; Kritik = 72; OtoKapat = $true }
if (Test-Path $ConfigFile) {
    try {
        $j = Get-Content $ConfigFile -Raw | ConvertFrom-Json
        if ($j.Uyari) { $script:Cfg.Uyari = [int]$j.Uyari }
        if ($j.Kritik) { $script:Cfg.Kritik = [int]$j.Kritik }
        if ($null -ne $j.OtoKapat) { $script:Cfg.OtoKapat = [bool]$j.OtoKapat }
    } catch {}
}
function Save-Cfg {
    try { $script:Cfg | ConvertTo-Json | Set-Content -Path $ConfigFile -Encoding UTF8 } catch {}
}

# ---------- Sicaklik okuma ----------
function Get-LhmTemps {
    $res = @()
    foreach ($ns in 'root\LibreHardwareMonitor', 'root\OpenHardwareMonitor') {
        $s = @(Get-CimInstance -Namespace $ns -ClassName Sensor | Where-Object { $_.SensorType -eq 'Temperature' })
        if ($s.Count -eq 0) { continue }
        $hwName = @{}
        foreach ($h in @(Get-CimInstance -Namespace $ns -ClassName Hardware)) { $hwName[[string]$h.Identifier] = [string]$h.Name }
        foreach ($g in ($s | Group-Object Parent)) {
            $id = [string]$g.Name
            $kind = $null
            if ($id -match 'cpu') { $kind = 'CPU' }
            elseif ($id -match 'gpu') { $kind = 'GPU' }
            elseif ($id -match 'nvme|hdd|ssd') { $kind = 'DISK' }
            if (-not $kind) { continue }
            $vals = @($g.Group | Where-Object { $_.Name -notmatch 'Limit|Max|Critical|Distance|Warning|Target' -and $_.Value -gt 0 -and $_.Value -lt 130 })
            if ($vals.Count -eq 0) { continue }
            $max = ($vals | Measure-Object -Property Value -Maximum).Maximum
            $nm = $hwName[$id]
            if (-not $nm) { $nm = $id }
            $res += [pscustomobject]@{ Key = $id; Kind = $kind; Name = $nm; Temp = [int][math]::Round($max) }
        }
        if ($res.Count -gt 0) { break }
    }
    return $res
}

function Get-FallbackTemps($have) {
    $res = @()
    $haveCpu = @($have | Where-Object { $_.Kind -eq 'CPU' }).Count -gt 0
    $haveGpu = @($have | Where-Object { $_.Kind -eq 'GPU' }).Count -gt 0
    $haveDisk = @($have | Where-Object { $_.Kind -eq 'DISK' }).Count -gt 0

    if (-not $haveCpu) {
        $t = @()
        foreach ($x in @(Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature)) {
            $c = [math]::Round($x.CurrentTemperature / 10 - 273.15)
            if ($c -gt 10 -and $c -lt 120) { $t += $c }
        }
        if ($t.Count -eq 0) {
            foreach ($x in @(Get-CimInstance -ClassName Win32_PerfFormattedData_Counters_ThermalZoneInformation)) {
                $c = [math]::Round($x.Temperature - 273.15)
                if ($c -gt 10 -and $c -lt 120) { $t += $c }
            }
        }
        if ($t.Count -gt 0) {
            $res += [pscustomobject]@{ Key = 'cpu-acpi'; Kind = 'CPU'; Name = 'Islemci / sistem bolgesi'; Temp = [int]($t | Measure-Object -Maximum).Maximum }
        }
    }

    if (-not $haveGpu) {
        $smi = $null
        $cmd = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $smi = $cmd.Source }
        if (-not $smi) {
            foreach ($p in 'C:\Windows\System32\nvidia-smi.exe', 'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe') {
                if (Test-Path $p) { $smi = $p; break }
            }
        }
        if ($smi) {
            $o = & $smi --query-gpu=name,temperature.gpu --format=csv,noheader,nounits 2>$null
            $i = 0
            foreach ($line in @($o)) {
                $p = ([string]$line) -split ',\s*'
                if ($p.Count -ge 2 -and $p[1].Trim() -match '^\d+$') {
                    $res += [pscustomobject]@{ Key = "nv$i"; Kind = 'GPU'; Name = $p[0].Trim(); Temp = [int]$p[1].Trim() }
                }
                $i++
            }
        }
    }

    if (-not $haveDisk) {
        foreach ($d in @(Get-PhysicalDisk)) {
            $c = $d | Get-StorageReliabilityCounter
            if ($c -and $c.Temperature -gt 0 -and $c.Temperature -lt 130) {
                $tip = 'SSD'
                if ($d.MediaType -eq 'HDD') { $tip = 'HDD' }
                elseif ($d.BusType -eq 'NVMe') { $tip = 'NVMe SSD' }
                $res += [pscustomobject]@{ Key = "disk$($d.DeviceId)"; Kind = 'DISK'; Name = "$tip - $($d.FriendlyName)"; Temp = [int]$c.Temperature }
            }
        }
    }
    return $res
}

function Get-AllTemps {
    $a = @(Get-LhmTemps)
    $b = @(Get-FallbackTemps $a)
    $all = @($a) + @($b)
    return @($all | Sort-Object { switch ($_.Kind) { 'CPU' { 0 } 'GPU' { 1 } default { 2 } } }, Name)
}

# ---------- Arayuz ----------
function Col($r, $g, $b) { return [System.Drawing.Color]::FromArgb($r, $g, $b) }
$cBg = Col 18 20 28
$cCard = Col 30 34 46
$cText = Col 235 238 245
$cGray = Col 140 148 165

function Get-State($t) {
    if ($t -ge $script:Cfg.Kritik) { return @('KRİTİK', (Col 235 64 52)) }
    if ($t -ge $script:Cfg.Uyari) { return @('SICAK', (Col 255 140 0)) }
    if ($t -ge ($script:Cfg.Uyari - 10)) { return @('Ilık', (Col 255 214 10)) }
    return @('Normal', (Col 52 199 89))
}

function New-Lbl($text, $x, $y, $w, $h, $size, $bold, $color) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.Size = New-Object System.Drawing.Size($w, $h)
    $style = [System.Drawing.FontStyle]::Regular
    if ($bold) { $style = [System.Drawing.FontStyle]::Bold }
    $l.Font = New-Object System.Drawing.Font('Segoe UI', $size, $style)
    $l.ForeColor = $color
    $l.BackColor = [System.Drawing.Color]::Transparent
    $l.AutoEllipsis = $true
    return $l
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'PC Sıcaklık İzleyici'
$form.Size = New-Object System.Drawing.Size(790, 590)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.BackColor = $cBg

$cpuName = ''
$p1 = Get-CimInstance Win32_Processor | Select-Object -First 1
if ($p1) { $cpuName = ([string]$p1.Name).Trim() }
$ramGb = 0
$cs = Get-CimInstance Win32_ComputerSystem
if ($cs) { $ramGb = [math]::Round($cs.TotalPhysicalMemory / 1GB) }
$gpuName = ''
$v1 = Get-CimInstance Win32_VideoController | Select-Object -First 1
if ($v1) { $gpuName = ([string]$v1.Name).Trim() }

$form.Controls.Add((New-Lbl 'PC Sıcaklık İzleyici' 16 10 500 40 20 $true $cText))
$form.Controls.Add((New-Lbl "$cpuName   |   $ramGb GB RAM   |   $gpuName" 18 54 740 22 9 $false $cGray))

$flow = New-Object System.Windows.Forms.FlowLayoutPanel
$flow.Location = New-Object System.Drawing.Point(8, 88)
$flow.Size = New-Object System.Drawing.Size(760, 340)
$flow.AutoScroll = $true
$flow.BackColor = $cBg
$form.Controls.Add($flow)

# Ayar paneli
$pnl = New-Object System.Windows.Forms.Panel
$pnl.Location = New-Object System.Drawing.Point(16, 438)
$pnl.Size = New-Object System.Drawing.Size(750, 56)
$pnl.BackColor = $cCard
$form.Controls.Add($pnl)

$pnl.Controls.Add((New-Lbl 'Uyarı (°C):' 12 17 80 22 10 $false $cText))
$nUyari = New-Object System.Windows.Forms.NumericUpDown
$nUyari.Location = New-Object System.Drawing.Point(92, 14)
$nUyari.Size = New-Object System.Drawing.Size(56, 26)
$nUyari.Minimum = 30; $nUyari.Maximum = 100
$nUyari.Value = [decimal]$script:Cfg.Uyari
$pnl.Controls.Add($nUyari)

$pnl.Controls.Add((New-Lbl 'Kritik (°C):' 164 17 84 22 10 $false $cText))
$nKritik = New-Object System.Windows.Forms.NumericUpDown
$nKritik.Location = New-Object System.Drawing.Point(250, 14)
$nKritik.Size = New-Object System.Drawing.Size(56, 26)
$nKritik.Minimum = 40; $nKritik.Maximum = 110
$nKritik.Value = [decimal]$script:Cfg.Kritik
$pnl.Controls.Add($nKritik)

$chk = New-Object System.Windows.Forms.CheckBox
$chk.Text = 'Kritikte bilgisayarı otomatik kapat'
$chk.Location = New-Object System.Drawing.Point(326, 15)
$chk.Size = New-Object System.Drawing.Size(270, 26)
$chk.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$chk.ForeColor = $cText
$chk.Checked = $script:Cfg.OtoKapat
$pnl.Controls.Add($chk)

$btnTest = New-Object System.Windows.Forms.Button
$btnTest.Text = 'Uyarıyı test et'
$btnTest.Location = New-Object System.Drawing.Point(610, 12)
$btnTest.Size = New-Object System.Drawing.Size(126, 30)
$btnTest.FlatStyle = 'Flat'
$btnTest.ForeColor = $cText
$btnTest.BackColor = (Col 52 60 82)
$pnl.Controls.Add($btnTest)

$lblStatus = New-Lbl 'Başlatılıyor...' 18 502 740 40 9 $false $cGray
$lblStatus.AutoEllipsis = $false
$form.Controls.Add($lblStatus)

# Tepsi simgesi
$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = [System.Drawing.SystemIcons]::Information
$notify.Text = 'PC Sıcaklık İzleyici'
$notify.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miAc = $menu.Items.Add('Aç')
$miCik = $menu.Items.Add('Çıkış')
$notify.ContextMenuStrip = $menu

$script:cards = @{}
$script:crit = @{}
$script:warned = @{}
$script:tick = 0
$script:snooze = [datetime]::MinValue
$script:shutting = $false
$script:exiting = $false
$script:busy = $false

function New-Card($key, $kind, $title) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Object System.Drawing.Size(240, 126)
    $p.Margin = New-Object System.Windows.Forms.Padding(8)
    $p.BackColor = $cCard
    $kindText = $kind
    if ($kind -eq 'DISK') { $kindText = 'DİSK' }
    $p.Controls.Add((New-Lbl $kindText 12 8 80 18 9 $true $cGray))
    $p.Controls.Add((New-Lbl $title 12 26 216 20 9 $false $cText))
    $lv = New-Lbl '--' 10 44 130 50 26 $true $cText
    $p.Controls.Add($lv)
    $ls = New-Lbl '' 140 58 92 24 11 $true $cText
    $p.Controls.Add($ls)
    $lm = New-Lbl '' 12 88 216 16 8 $false $cGray
    $p.Controls.Add($lm)
    $bg = New-Object System.Windows.Forms.Panel
    $bg.Location = New-Object System.Drawing.Point(12, 110)
    $bg.Size = New-Object System.Drawing.Size(216, 6)
    $bg.BackColor = (Col 52 58 76)
    $p.Controls.Add($bg)
    $fg = New-Object System.Windows.Forms.Panel
    $fg.Location = New-Object System.Drawing.Point(12, 110)
    $fg.Size = New-Object System.Drawing.Size(0, 6)
    $p.Controls.Add($fg)
    $fg.BringToFront()
    $flow.Controls.Add($p)
    $script:cards[$key] = @{ Value = $lv; State = $ls; Max = $lm; Bar = $fg; MaxTemp = 0 }
}

function Update-Card($t) {
    $c = $script:cards[$t.Key]
    $st = Get-State $t.Temp
    $c.Value.Text = "$($t.Temp)°C"
    $c.Value.ForeColor = $st[1]
    $c.State.Text = $st[0]
    $c.State.ForeColor = $st[1]
    if ($t.Temp -gt $c.MaxTemp) { $c.MaxTemp = $t.Temp }
    $c.Max.Text = "En yüksek (bu oturum): $($c.MaxTemp)°C"
    $w = [int]([math]::Min(216, [math]::Max(0, 216 * $t.Temp / 100)))
    $c.Bar.Width = $w
    $c.Bar.BackColor = $st[1]
}

function Write-TempLog($temps) {
    try {
        if (-not (Test-Path $LogFile)) { Set-Content -Path $LogFile -Value 'zaman,tur,ad,sicaklik' -Encoding UTF8 }
        $now = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        foreach ($t in $temps) {
            $nm = ([string]$t.Name).Replace(',', ' ')
            Add-Content -Path $LogFile -Value "$now,$($t.Kind),$nm,$($t.Temp)" -Encoding UTF8
        }
    } catch {}
}

function Start-CriticalShutdown($ad, $temp) {
    $script:shutting = $true
    & shutdown.exe /s /t 30 /c "Kritik sicaklik: $temp C. Bilgisayar 30 saniye icinde kapanacak."
    $script:cdLeft = 30
    $d = New-Object System.Windows.Forms.Form
    $script:cdForm = $d
    $d.Text = 'KRİTİK SICAKLIK'
    $d.Size = New-Object System.Drawing.Size(470, 240)
    $d.StartPosition = 'CenterScreen'
    $d.FormBorderStyle = 'FixedDialog'
    $d.ControlBox = $false
    $d.TopMost = $true
    $d.BackColor = (Col 70 18 18)
    $script:cdLabel = New-Lbl '' 20 18 420 110 12 $true (Col 255 255 255)
    $script:cdLabel.AutoEllipsis = $false
    $d.Controls.Add($script:cdLabel)
    $script:cdLabel.Text = "$($ad): $temp°C`nBilgisayar $($script:cdLeft) saniye içinde kapanacak."
    $b = New-Object System.Windows.Forms.Button
    $b.Text = 'KAPATMAYI İPTAL ET'
    $b.Location = New-Object System.Drawing.Point(20, 140)
    $b.Size = New-Object System.Drawing.Size(420, 46)
    $b.Font = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)
    $b.FlatStyle = 'Flat'
    $b.BackColor = (Col 255 255 255)
    $d.Controls.Add($b)
    $script:cdAd = $ad
    $script:cdTemp = $temp
    $script:cdTimer = New-Object System.Windows.Forms.Timer
    $script:cdTimer.Interval = 1000
    $script:cdTimer.add_Tick({
        $script:cdLeft--
        $script:cdLabel.Text = "$($script:cdAd): $($script:cdTemp)°C`nBilgisayar $($script:cdLeft) saniye içinde kapanacak."
        if ($script:cdLeft -le 0) { $script:cdTimer.Stop(); $script:cdForm.Close() }
    })
    $b.add_Click({
        & shutdown.exe /a
        $script:snooze = (Get-Date).AddMinutes(5)
        $script:cdTimer.Stop()
        $script:cdForm.Close()
    })
    $script:cdTimer.Start()
    [void]$d.ShowDialog()
    $script:cdTimer.Stop()
    $script:shutting = $false
}

function Invoke-Tick {
    $temps = @(Get-AllTemps)
    $script:tick++
    $now = Get-Date -Format 'HH:mm:ss'

    if ($temps.Count -eq 0) {
        $lblStatus.Text = "[$now] Hiç sıcaklık sensörü okunamadı. README dosyasındaki LibreHardwareMonitor adımına bak."
        return
    }

    foreach ($t in $temps) {
        if (-not $script:cards.ContainsKey($t.Key)) { New-Card $t.Key $t.Kind $t.Name }
        Update-Card $t
    }

    foreach ($t in $temps) {
        if ($t.Temp -ge $script:Cfg.Uyari) {
            if (-not $script:warned[$t.Key]) {
                $script:warned[$t.Key] = $true
                [System.Media.SystemSounds]::Exclamation.Play()
                $notify.ShowBalloonTip(8000, 'Sıcaklık uyarısı', "$($t.Name): $($t.Temp)°C (uyarı limiti $($script:Cfg.Uyari)°C)", [System.Windows.Forms.ToolTipIcon]::Warning)
            }
        } elseif ($t.Temp -lt ($script:Cfg.Uyari - 3)) {
            $script:warned[$t.Key] = $false
        }

        if ($t.Temp -ge $script:Cfg.Kritik) { $script:crit[$t.Key] = 1 + [int]$script:crit[$t.Key] } else { $script:crit[$t.Key] = 0 }
    }

    if ($script:tick % 10 -eq 1) { Write-TempLog $temps }

    $hasCpu = @($temps | Where-Object { $_.Kind -eq 'CPU' }).Count -gt 0
    $hasGpu = @($temps | Where-Object { $_.Kind -eq 'GPU' }).Count -gt 0
    $msg = "[$now] $($temps.Count) sensör okunuyor."
    if (-not ($hasCpu -and $hasGpu)) {
        $msg += ' İşlemci veya ekran kartı görünmüyorsa LibreHardwareMonitor programını açık tut (README).'
    }
    $lblStatus.Text = $msg

    if ($script:Cfg.OtoKapat -and -not $script:shutting -and ((Get-Date) -gt $script:snooze)) {
        foreach ($t in $temps) {
            if ($script:crit[$t.Key] -ge 3) {
                Start-CriticalShutdown $t.Name $t.Temp
                $script:crit[$t.Key] = 0
                break
            }
        }
    }
}

# ---------- Olaylar ----------
$nUyari.add_ValueChanged({
    $script:Cfg.Uyari = [int]$nUyari.Value
    if ($script:Cfg.Kritik -le $script:Cfg.Uyari) {
        $script:Cfg.Kritik = $script:Cfg.Uyari + 1
        if ($script:Cfg.Kritik -le $nKritik.Maximum) { $nKritik.Value = [decimal]$script:Cfg.Kritik }
    }
    Save-Cfg
})
$nKritik.add_ValueChanged({
    $v = [int]$nKritik.Value
    if ($v -le $script:Cfg.Uyari) { $v = $script:Cfg.Uyari + 1; $nKritik.Value = [decimal]$v }
    $script:Cfg.Kritik = $v
    Save-Cfg
})
$chk.add_CheckedChanged({
    $script:Cfg.OtoKapat = $chk.Checked
    Save-Cfg
})
$btnTest.add_Click({
    [System.Media.SystemSounds]::Exclamation.Play()
    $notify.ShowBalloonTip(5000, 'Test uyarısı', 'Uyarılar böyle görünecek. Her şey çalışıyor.', [System.Windows.Forms.ToolTipIcon]::Warning)
})

$restore = {
    $form.Show()
    $form.WindowState = 'Normal'
    $form.Activate()
}
$notify.add_DoubleClick($restore)
$miAc.add_Click($restore)
$miCik.add_Click({
    $script:exiting = $true
    $notify.Visible = $false
    $form.Close()
    [System.Windows.Forms.Application]::Exit()
})

$form.add_FormClosing({
    param($s, $e)
    if ($e.CloseReason -eq 'UserClosing' -and -not $script:exiting) {
        $e.Cancel = $true
        $form.Hide()
        $notify.ShowBalloonTip(3000, 'Sıcaklık İzleyici', 'Arka planda çalışmaya devam ediyor. Kapatmak için tepsideki simgeye sağ tıkla.', [System.Windows.Forms.ToolTipIcon]::Info)
    }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$timer.add_Tick({
    if ($script:busy) { return }
    $script:busy = $true
    try { Invoke-Tick }
    catch { try { Add-Content -Path $ErrLog -Value "$(Get-Date -Format s) $($_.Exception.Message)" } catch {} }
    finally { $script:busy = $false }
})

$form.add_Shown({
    if ($Gizli) { $form.Hide() }
})

try { Invoke-Tick } catch { try { Add-Content -Path $ErrLog -Value "$(Get-Date -Format s) $($_.Exception.Message)" } catch {} }
$timer.Start()
[System.Windows.Forms.Application]::Run($form)

$notify.Visible = $false
$notify.Dispose()

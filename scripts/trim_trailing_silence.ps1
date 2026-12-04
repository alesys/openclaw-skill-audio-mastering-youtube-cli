<#
.SYNOPSIS
  Recorta el silencio final de archivos de audio preservando el decay natural.

.DESCRIPTION
  Detecta el silencio al FINAL del archivo (no toca el inicio ni los silencios
  internos), corta dejando un pequeno colchon despues del decay y aplica un
  fade-out corto para evitar el "click" de un corte seco.

  Solo recorta si el archivo realmente termina en silencio; los que terminan
  sobre la voz se copian intactos. Conserva codec/bitrate/sample-rate/canales
  del MP3 de origen.

  Acepta un archivo o una carpeta (procesa por lote con -Filter).

  Receta por defecto = preset "tight" calibrado con la voz de Steph:
    -NoiseDb -45  -MinSilence 0.1  -Pad 0.08  -Fade 0.02

.EXAMPLE
  # Lote, escribe en <carpeta>-trimmed\
  trim_trailing_silence.ps1 -Path "sound-assets\steph"

.EXAMPLE
  # Sobrescribe in situ (los originales viven en git)
  trim_trailing_silence.ps1 -Path "sound-assets\steph" -InPlace

.EXAMPLE
  # Preset conservador (mas colchon, menos riesgo de morder el decay)
  trim_trailing_silence.ps1 -Path "in.mp3" -NoiseDb -50 -MinSilence 0.3 -Pad 0.15 -Fade 0.03
#>
param(
  [Parameter(Mandatory=$true)][string]$Path,   # archivo o carpeta
  [string]$OutDir = "",                          # destino; vacio => <carpeta>-trimmed o <base>_trim
  [switch]$InPlace,                              # sobrescribe el original
  [string]$Filter = "*.mp3",                     # patron cuando Path es carpeta
  [double]$NoiseDb = -45,                         # umbral de silencio (dB)
  [double]$MinSilence = 0.1,                      # silencio minimo para contar (s)
  [double]$Pad = 0.08,                            # colchon tras el decay (s)
  [double]$Fade = 0.02,                           # fade-out en el nuevo final (s)
  [double]$EofEps = 0.15                          # tolerancia para "termina en silencio" (s)
)

# "Continue" (no "Stop"): en PS 5.1 el stderr de ffmpeg capturado con 2>&1 se
# convertiria en error terminante. Los errores reales se lanzan con `throw` y se
# verifica $LASTEXITCODE tras cada render.
$ErrorActionPreference = "Continue"
$ci = [System.Globalization.CultureInfo]::InvariantCulture
function Inv([double]$x) { return $x.ToString("0.######", $ci) }
function ToD($s) {
  if ($null -eq $s) { return $null }
  $t = ([string]$s).Trim()
  if ($t -eq "" -or $t -eq "N/A") { return $null }
  return [double]::Parse($t, [System.Globalization.NumberStyles]::Float, $ci)
}

if (-not (Test-Path -LiteralPath $Path)) { throw "No existe la ruta: $Path" }

$item = Get-Item -LiteralPath $Path
$isFolder = $item.PSIsContainer
if ($isFolder) {
  $files = @(Get-ChildItem -LiteralPath $Path -Filter $Filter -File | Sort-Object Name)
} else {
  $files = @($item)
}
if ($files.Count -eq 0) { throw "Sin archivos que procesar en: $Path" }

# Modo de salida
$mode = "suffix"
if ($InPlace) {
  $mode = "inplace"
} elseif ($OutDir -ne "") {
  $mode = "dir"
} elseif ($isFolder) {
  $OutDir = "$($item.FullName)-trimmed"
  $mode = "dir"
}
if ($mode -eq "dir" -and -not (Test-Path -LiteralPath $OutDir)) {
  New-Item -ItemType Directory -Path $OutDir | Out-Null
}

$nTrim = 0; $nCopy = 0
"{0,-22} {1,8} {2,8} {3}" -f "FILE","ORIG","NEW","ACTION"

foreach ($f in $files) {
  $src = $f.FullName
  $ext = $f.Extension.ToLowerInvariant()

  $D = ToD (& ffprobe -v error -show_entries format=duration -of default=nk=1:nw=1 "$src")
  if ($null -eq $D) { Write-Host "  SKIP (sin duracion): $($f.Name)"; continue }

  $log = & ffmpeg -hide_banner -nostats -i "$src" -af "silencedetect=noise=$(Inv $NoiseDb)dB:d=$(Inv $MinSilence)" -f null NUL 2>&1 | Out-String
  $sm = [regex]::Matches($log, 'silence_start:\s*([0-9.]+)')
  $em = [regex]::Matches($log, 'silence_end:\s*([0-9.]+)')
  $ls = if ($sm.Count -gt 0) { ToD $sm[$sm.Count-1].Groups[1].Value } else { $null }
  $le = if ($em.Count -gt 0) { ToD $em[$em.Count-1].Groups[1].Value } else { $null }

  # Solo el ultimo tramo que llega al final del archivo cuenta como silencio final
  $trailing = $false; $soundend = $ls
  if ($null -ne $ls) {
    if ($null -eq $le -or $le -lt $ls) { $trailing = $true }
    elseif (($D - $le) -lt $EofEps) { $trailing = $true }
  }

  $doTrim = $false; $ne = $D; $st = 0
  if ($trailing) {
    $ne = $soundend + $Pad
    if ($ne -lt ($D - 0.005)) { $st = [math]::Max(0, $ne - $Fade); $doTrim = $true }
    else { $ne = $D }
  }

  # Destino
  switch ($mode) {
    "inplace" { $dst = Join-Path $f.DirectoryName ("__trim_tmp_" + $f.Name) }
    "dir"     { $dst = Join-Path $OutDir $f.Name }
    default   { $dst = Join-Path $f.DirectoryName ($f.BaseName + "_trim" + $f.Extension) }
  }

  if ($doTrim) {
    # Codec de salida: WAV/FLAC nativos; cualquier otro => MP3 preservando parametros
    if ($ext -eq ".wav") {
      $enc = @("-c:a","pcm_s24le")
    } elseif ($ext -eq ".flac") {
      $enc = @("-c:a","flac")
    } else {
      $sr = (& ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate -of default=nk=1:nw=1 "$src").Trim()
      $ch = (& ffprobe -v error -select_streams a:0 -show_entries stream=channels   -of default=nk=1:nw=1 "$src").Trim()
      $br = (& ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate    -of default=nk=1:nw=1 "$src").Trim()
      $brk = if ($br -match '^\d+$') { [int]([int]$br / 1000) } else { 192 }
      $enc = @("-c:a","libmp3lame","-b:a","${brk}k")
      if ($sr -match '^\d+$') { $enc += @("-ar",$sr) }
      if ($ch -match '^\d+$') { $enc += @("-ac",$ch) }
    }

    $af = "afade=t=out:st=$(Inv $st):d=$(Inv $Fade)"
    & ffmpeg -hide_banner -loglevel error -y -i "$src" -t "$(Inv $ne)" -af "$af" @enc "$dst"
    if ($LASTEXITCODE -ne 0) { throw "Fallo el recorte de: $($f.Name)" }

    if ($mode -eq "inplace") {
      Copy-Item -LiteralPath $dst -Destination $src -Force
      Remove-Item -LiteralPath $dst -Force
    }
    $nTrim++
    "{0,-22} {1,8} {2,8} {3}" -f $f.Name, (Inv $D), (Inv $ne), "trimmed"
  } else {
    if ($mode -ne "inplace") { Copy-Item -LiteralPath $src -Destination $dst -Force }
    $nCopy++
    "{0,-22} {1,8} {2,8} {3}" -f $f.Name, (Inv $D), (Inv $D), "copied (termina en voz)"
  }
}

Write-Host ""
Write-Host ("Listo. Recortados: {0} | Copiados: {1} | Total: {2}" -f $nTrim, $nCopy, $files.Count)
if ($mode -eq "dir") { Write-Host "Salida: $OutDir" }
elseif ($mode -eq "inplace") { Write-Host "Sobrescrito in situ (originales recuperables via git)." }

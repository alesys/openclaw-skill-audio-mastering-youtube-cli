---
name: audio-mastering-cli
description: CLI audio mastering without a reference track using ffmpeg; accepts audio or video inputs and outputs mastered WAV/MP3 or remuxed MP4. Also trims trailing silence (decay-preserving) on single files or whole folders.
---

# Audio Mastering CLI

Usa este skill cuando el usuario quiera masterizar audio sin referencia, por CLI, sobre archivo de audio o video.

## Entradas soportadas
- Audio: `wav`, `aiff`, `flac`, `mp3`, `m4a`
- Video: `mp4`, `mov`, `m4v`, `mkv`, `webm`

## Flujo
1. Verifica que existe el archivo de entrada.
2. Ejecuta:
   `powershell -ExecutionPolicy Bypass -File "{baseDir}/scripts/master_media.ps1" -InputFile "<ruta-archivo>" -MakeMp3`
3. Entrega salidas:
   - WAV master: `<base>_master.wav`
   - MP3 master: `<base>_master.mp3` (si `-MakeMp3`)
   - Si la entrada es video: `<base>_master.mp4` con video original + audio masterizado AAC 320k
4. Reporta loudness/true peak del log.

## Cadena aplicada
- `highpass` + `lowpass`
- EQ suave de correccion/mejora
- `acompressor`
- `alimiter`
- `loudnorm` dos pasadas (objetivo conservador multiplaforma)

## Recorte de silencio final (decay-preserving)
Quita el silencio muerto al FINAL de los archivos sin matar el decay natural ni
provocar el "click" de un corte seco. Solo recorta lo que de verdad termina en
silencio; lo que termina sobre la voz se copia intacto. Conserva codec, bitrate,
sample-rate y canales del MP3 de origen. Acepta un archivo o una carpeta (lote).

Como funciona: detecta el ultimo tramo de silencio que llega al final (EOF),
corta en `fin_de_sonido + Pad` y aplica un fade-out de `Fade` segundos.

Preset por defecto = "tight" (calibrado con la voz de Steph):
`-NoiseDb -45  -MinSilence 0.1  -Pad 0.08  -Fade 0.02`
Preset conservador (mas margen de decay): `-NoiseDb -50 -MinSilence 0.3 -Pad 0.15 -Fade 0.03`

Uso por lote (escribe en `<carpeta>-trimmed\`, no toca los originales):
`powershell -ExecutionPolicy Bypass -File "{baseDir}/scripts/trim_trailing_silence.ps1" -Path "<carpeta>"`

Sobrescribir in situ (originales recuperables via git):
`powershell -ExecutionPolicy Bypass -File "{baseDir}/scripts/trim_trailing_silence.ps1" -Path "<carpeta>" -InPlace`

Como paso del mastering (recorta el WAV master antes de exportar MP3/MP4):
`powershell -ExecutionPolicy Bypass -File "{baseDir}/scripts/master_media.ps1" -InputFile "<archivo>" -MakeMp3 -TrimTrailingSilence`
(Se omite automaticamente para entradas de video: cambiar la duracion del audio desincronizaria el video.)

## Verificacion opcional
`ffmpeg -hide_banner -i "<archivo_master.wav>" -af "loudnorm=I=-14:TP=-1:LRA=7:print_format=summary" -f null NUL`

## Notas
- Para video: se conserva el stream de video (`-c:v copy`) y solo se reemplaza audio.
- Si hay avisos de clipping interno en EQ, bajar input o ganancias de EQ y reexportar.
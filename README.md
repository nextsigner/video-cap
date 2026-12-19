# video-cap

App QML para [Runik](https://github.com/nextsigner/runik) que **graba video con la cámara frontal o trasera**,
también en **cámara rápida** (como las películas de Chaplin), y **transmite en vivo por RTMP**. Para el vivo
puede pedirle a la PC, a través de [wsrun](https://github.com/nextsigner/wsrun), que arranque el servidor
[rtmp-server](https://github.com/nextsigner/rtmp-server) y reciba lo que manda el celular.

Repositorio: https://github.com/nextsigner/video-cap

## Probarlo

1. Instalar **Runik v1.12.19.1 o más nuevo** desde
   [Runik Releases](https://github.com/nextsigner/runik/releases/latest):
   - `..._arm64-v8a.apk`: celulares de 64 bits, casi todos los actuales.
   - `..._armeabi-v7a.apk`: equipos de 32 bits.
2. Abrir Runik, escribir `https://github.com/nextsigner/video-cap` y tocar **Actualizar**.
3. Aceptar los permisos de cámara y micrófono.

Desde la PC, con el celular conectado por USB:

```sh
adb shell am start -n org.unikode.runik/org.qtproject.qt.android.bindings.QtActivity \
    --es runik_param "git=https://github.com/nextsigner/video-cap"
```

## Botones

| Botón | Qué hace |
|---|---|
| **Frontal / Trasera** | Cambia de cámara (no mientras graba). |
| **Normal** | Graba video y sonido a velocidad normal. |
| **Rápida** | Cámara rápida: toma pocos cuadros por segundo y el video se ve acelerado. Sin sonido. El botón **Rápida x10 · Cambiar** abre sus opciones. |
| **● Grabar / ■ Detener** | Empieza y termina la grabación. Arriba se ve el tiempo. |
| **En vivo** | Transmite por RTMP. Mientras está en vivo los botones se esconden: tocar la pantalla los muestra. |
| **▶ Último** | Reproduce el último video grabado. |
| **Ajustes** | Datos del servidor RTMP y de wsrun. |

La letra es grande (el doble de lo común), para personas que no ven bien: se cambia con `escala` en
`main.qml`.

Los videos se guardan en `Documents/video-cap/` del celular (`video_AAAAMMDD_HHMMSS.mp4` y
`rapida_AAAAMMDD_HHMMSS.mp4`).

### Cámara rápida

Se elige cuántos cuadros por segundo toma la cámara (1, 2, 3, 5, 8, 12 o 16) y a cuántos va el video (24 o 30).
Con 3 y 30 se ve 10 veces más rápido: un minuto grabado dura 6 segundos. El botón **Chaplin** pone 12 y 24
(el doble de rápido) en blanco y negro.

La hace `CamaraRapida`, un plugin en C++ que está en este mismo repositorio (`src/`, compilado en
`lib/<abi>/libvideocap.so`). Toma los cuadros de lo que ya muestra la cámara y les pone el tiempo del video,
no el real: por eso se ve acelerado.

## En vivo

La transmisión la hace [runik-stream-plugin](https://github.com/nextsigner/runik-stream-plugin), que se
descarga solo la primera vez. Transmite **la pantalla** del celular: por eso, en vivo, la cámara ocupa toda la
pantalla y los botones se esconden. Android pide permiso para capturar la pantalla cada vez.

### Con el servidor en la PC (wsrun)

```
video-cap (celular) ──JSON──> jsonwss (sala "wsrun") ──JSON──> wsrun (PC) ──> arranca rtmp-server
video-cap (celular) ──────────────── RTMP :1935 ──────────────────────────> rtmp-server (PC)
```

1. En la PC (por ejemplo la Mac Mini) tienen que estar corriendo **jsonwss** y **wsrun**
   (ver [wsrun](https://github.com/nextsigner/wsrun)). Para el servidor hace falta `wine` y, para verlo ahí
   mismo, `ffplay`.
2. **La IP de la PC se busca sola.** Al abrir video-cap (y al tocar **En vivo**) prueba la IP guardada; si no
   contesta en 5 segundos, o no hay ninguna, recorre la red del celular en orden (192.168.1.2, .3, .4… hasta .254)
   hasta que **wsrun** contesta. La IP encontrada queda guardada para la próxima vez. Recorrer toda la red tarda
   menos de 30 segundos. En **Ajustes** está **Buscar wsrun** para buscarla a mano y el campo para escribirla.
3. En **Ajustes**, la clave de wsrun (`./wsrun.sh clave` en la PC). **Probar conexión** muestra si wsrun contesta.
4. **En vivo**: video-cap le pide a wsrun que arranque el servidor (si no está bajado, lo clona en
   `~/rtmp-server`; si ya está corriendo, lo deja) y transmite a `rtmp://IP-de-la-PC:1935/live/videocap`.
5. Para verlo: **Ver en la PC (ffplay)** en Ajustes, o desde cualquier reproductor (VLC, ffplay, OBS)
   `rtmp://IP-de-la-PC:1935/live/videocap`. **Apagar servidor** lo cierra.

El comando que arranca el servidor se puede cambiar en Ajustes. El de fábrica es:

```sh
cd ~/rtmp-server || git clone https://github.com/nextsigner/rtmp-server ~/rtmp-server
pgrep -f nginx.exe || setsid nohup wine nginx.exe &
```

Si el firewall de la PC está activo: `sudo ufw allow 1935/tcp`.

### Con otro servidor

En Ajustes, **Otro**: la dirección (`rtmp://` o `rtmps://`, por ejemplo la de YouTube) y la clave.

## Compilar el plugin

En la PC, con el mismo Qt que Runik (6.11.1):

```sh
sh compilar.sh        # 64 y 32 bits. Uno solo: sh compilar.sh 64
git add lib && git commit -m "Plugin compilado" && git push
```

Si se sube otra versión del plugin, Runik la usa después de cerrarlo y volverlo a abrir.

### `CamaraRapida` (`import runik.VideoCap`)

| Miembro | Para qué |
|---|---|
| `videoSink` | El `videoSink` del `VideoOutput` que muestra la cámara. |
| `cuadrosCaptura`, `cuadrosVideo` | Cuadros por segundo que toma y a los que va el video (3 y 30). |
| `blancoYNegro`, `ladoMaximo` | Filtro y tamaño máximo del video (1280). |
| `archivo` | Dónde guarda el `.mp4`. |
| `iniciar()`, `detener()` | `iniciar` devuelve falso si falta algo: ver `error`. |
| `grabando`, `cuadros`, `segundosVideo`, `segundosReales`, `error` | Estado. |
| `terminado(archivo, error)` | Señal: el video quedó guardado (o no). |

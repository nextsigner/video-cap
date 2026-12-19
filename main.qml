import QtQuick
import QtQuick.Controls
import QtCore
import QtMultimedia

// video-cap: graba la cámara frontal o trasera, en velocidad normal o en "cámara rápida"
// (pocos cuadros por segundo, se ve acelerado como las películas de Chaplin), y transmite en
// vivo por RTMP. Para transmitir puede pedirle a la PC (wsrun) que arranque el servidor RTMP.
//
// - Velocidad normal: MediaRecorder de Qt (video + micrófono).
// - Cámara rápida: CamaraRapida, del plugin de este mismo repositorio (lib/<abi>/libvideocap.so).
// - En vivo: runik-stream-plugin, que transmite la pantalla: mientras está en vivo la cámara ocupa
//   toda la pantalla y los botones se esconden (tocar la pantalla los muestra).

Window {
    id: app
    visible: true
    width: 540
    height: 960
    visibility: Qt.platform.os === 'android' ? Window.FullScreen : Window.Windowed
    title: "video-cap"
    color: "black"

    readonly property string version: "1.2.0"
    // Tamaño de letra de toda la pantalla. Ricardo no ve bien: va al doble del tamaño común
    // (escala 2). Todo lo demás (botones, márgenes) se calcula a partir de fs.
    readonly property real escala: 2
    readonly property real fs: Math.max(14, Math.min(width, height) / 28) * escala
    readonly property color cVerde: "#00ff44"
    readonly property color cRojo: "#ff3b3b"
    readonly property color cFondo: "#cc000000"

    property bool usarFrontal: cfg.frontal
    property bool rapida: cfg.rapida
    property bool verAjustes: false
    property bool verRapida: false      // pantalla de opciones de cámara rápida
    property bool verControles: true
    property string aviso: ""
    property string ultimoVideo: cfg.ultimoVideo
    property string paso: "inicio"
    property string errorCam: ""

    Settings {
        id: cfg
        category: "video-cap"
        property bool frontal: false
        property bool rapida: false
        property real cuadrosCaptura: 12
        property int cuadrosVideo: 24
        property bool blancoYNegro: false
        property string ultimoVideo: ""
        // En vivo
        property bool usarPc: true
        property string jsonwss: ""      // se completa solo: la IP donde se encontró wsrun
        property string sala: "wsrun"
        property string claveWsrun: ""
        property string rtmp: "rtmp://192.168.1.12:1935/live"
        property string claveStream: "videocap"
        property string cmdIniciar: "cd ~/rtmp-server 2>/dev/null || { git clone -q https://github.com/nextsigner/rtmp-server ~/rtmp-server && cd ~/rtmp-server; } || exit 1; if pgrep -f nginx.exe >/dev/null; then echo 'El servidor RTMP ya estaba corriendo'; else setsid nohup wine nginx.exe >/dev/null 2>&1 </dev/null & sleep 4; if pgrep -f nginx.exe >/dev/null; then echo 'Servidor RTMP iniciado'; else echo 'No arrancó nginx.exe'; exit 1; fi; fi"
        property string cmdVer: "DISPLAY=:0 setsid nohup ffplay -fflags nobuffer -window_title video-cap rtmp://127.0.0.1:1935/live/CLAVE >/dev/null 2>&1 </dev/null & echo 'Abriendo ffplay en la PC'"
        property string cmdApagar: "pkill -f nginx.exe; pkill -f 'ffplay.*video-cap'; echo 'Servidor RTMP apagado'"
    }

    function decir(t) {
        if (t !== "" && typeof accesibilidad !== "undefined") accesibilidad.anunciar(t)
    }
    function avisar(t) {
        aviso = t
        tAviso.restart()
        decir(t)
        console.log("video-cap: " + t)
    }
    Timer { id: tAviso; interval: 5000; onTriggered: app.aviso = "" }

    function dosCifras(n) { return (n < 10 ? "0" : "") + n }
    function reloj(seg) {
        seg = Math.max(0, Math.floor(seg))
        return dosCifras(Math.floor(seg / 60)) + ":" + dosCifras(seg % 60)
    }
    function carpeta() {
        let c = (typeof unik !== "undefined") ? String(unik.getPath(3)) + "/video-cap"
                                               : StandardPaths.writableLocation(StandardPaths.MoviesLocation).toString().replace("file://", "")
        if (typeof unik !== "undefined" && !unik.folderExist(c)) unik.mkdir(c)
        return c
    }
    function nombreArchivo(prefijo) {
        let d = new Date()
        return carpeta() + "/" + prefijo + "_" + d.getFullYear() + dosCifras(d.getMonth() + 1) + dosCifras(d.getDate())
                + "_" + dosCifras(d.getHours()) + dosCifras(d.getMinutes()) + dosCifras(d.getSeconds()) + ".mp4"
    }

    // ---------------- Permisos ----------------
    CameraPermission { id: permCam }
    MicrophonePermission { id: permMic }
    readonly property bool hayPermiso: permCam.status === Qt.PermissionStatus.Granted
    function pedirPermisos() {
        if (permCam.status !== Qt.PermissionStatus.Granted) permCam.request()
        else if (permMic.status !== Qt.PermissionStatus.Granted) permMic.request()
    }
    Connections { target: permCam; function onStatusChanged() { app.pedirPermisos(); if (app.hayPermiso) app.abrir() } }

    // ---------------- Cámara ----------------
    MediaDevices { id: md }
    function buscarCamara(frontal) {
        let L = md.videoInputs
        let pos = frontal ? CameraDevice.FrontFace : CameraDevice.BackFace
        for (let i = 0; i < L.length; i++) if (L[i].position === pos) return L[i]
        return null
    }
    // Un formato moderado (hasta 1280x720) para que la cámara rápida y el vivo no pesen
    function elegirFormato(d) {
        let F = d.videoFormats, mejor = null
        for (let i = 0; i < F.length; i++) {
            let f = F[i]
            if (!f.pixelFormat) continue
            let w = f.resolution.width, h = f.resolution.height
            if (w > 1280 || h > 1280) continue
            if (!mejor || w * h > mejor.resolution.width * mejor.resolution.height
                    || (w * h === mejor.resolution.width * mejor.resolution.height && f.maxFrameRate > mejor.maxFrameRate))
                mejor = f
        }
        return mejor
    }
    // Android da error si se abre la cámara dos veces seguidas: primero se apaga
    function abrir() {
        cam.active = false
        errorCam = ""
        tAbrir.restart()
    }
    Timer {
        id: tAbrir
        interval: 400
        onTriggered: {
            if (!app.hayPermiso) { app.paso = "esperando permiso de cámara"; return }
            if (md.videoInputs.length === 0) { app.paso = "no hay cámaras"; return }
            let d = app.buscarCamara(app.usarFrontal) || md.defaultVideoInput
            cam.cameraDevice = d
            let f = null
            try { f = app.elegirFormato(d) } catch (e) { console.log("formato: " + e) }
            if (f) cam.cameraFormat = f
            cam.active = true
            app.paso = "encendida"
        }
    }
    function cambiarCamara() {
        if (grabando) { avisar("No se puede cambiar de cámara mientras graba"); return }
        cfg.frontal = !cfg.frontal
        abrir()
        decir(cfg.frontal ? "Cámara frontal" : "Cámara trasera")
    }

    CaptureSession {
        id: sesion
        camera: Camera {
            id: cam
            active: false
            onErrorOccurred: function (error, texto) {
                app.errorCam = (texto !== "" ? texto : "Error de cámara") + " (" + error + ")"
                app.avisar(app.errorCam)
            }
        }
        audioInput: AudioInput { id: mic }
        videoOutput: vista
        recorder: MediaRecorder {
            id: grabador
            mediaFormat {
                fileFormat: MediaFormat.MPEG4
                videoCodec: MediaFormat.VideoCodec.H264
                audioCodec: MediaFormat.AudioCodec.AAC
            }
            quality: MediaRecorder.HighQuality
            onRecorderStateChanged: {
                if (recorderState === MediaRecorder.StoppedState && app.archivoNormal !== "") {
                    let a = actualLocation.toString().replace("file://", "")
                    app.terminoVideo(a !== "" ? a : app.archivoNormal, "")
                    app.archivoNormal = ""
                }
            }
            onErrorOccurred: function (error, texto) {
                app.avisar("Error al grabar: " + texto)
                app.archivoNormal = ""
            }
        }
    }
    property string archivoNormal: ""
    readonly property string textoBusqueda: "Buscando wsrun: " + buscador.actual + " (" + buscador.probadas + " de " + buscador.total + ")"

    // ---------------- Cámara rápida (plugin de este repositorio) ----------------
    property var rapidaObj: null
    property string estadoPlugin: ""
    function cargarPlugin() {
        if (typeof plugins === "undefined") { estadoPlugin = "Esta versión de Runik no carga plugins"; return }
        if (plugins.cargar("video-cap")) { crearRapida(); return }
        estadoPlugin = "Descargando el plugin de cámara rápida…"
        plugins.instalar("video-cap")
    }
    Connections {
        target: typeof plugins !== "undefined" ? plugins : null
        ignoreUnknownSignals: true
        function onInstalado(nombre, ok, error) {
            if (nombre === "video-cap") {
                if (ok) app.crearRapida()
                else app.estadoPlugin = "No se pudo bajar el plugin: " + error
            } else if (nombre === "runik-stream-plugin") {
                if (ok) app.crearStream()
                else { app.avisar("No se pudo bajar runik-stream-plugin: " + error); app.pidiendoVivo = false }
            }
        }
    }
    function crearRapida() {
        try {
            rapidaObj = Qt.createQmlObject("import runik.VideoCap; CamaraRapida { }", app)
            rapidaObj.videoSink = vista.videoSink
            rapidaObj.terminado.connect(function (archivo, error) { app.terminoVideo(archivo, error) })
            estadoPlugin = ""
        } catch (e) {
            estadoPlugin = "No se pudo crear CamaraRapida: " + e
        }
    }

    readonly property bool grabandoNormal: grabador.recorderState === MediaRecorder.RecordingState
    readonly property bool grabandoRapida: rapidaObj !== null && rapidaObj.grabando
    readonly property bool grabando: grabandoNormal || grabandoRapida
    readonly property real velocidad: cfg.cuadrosVideo / cfg.cuadrosCaptura

    function grabar() {
        if (grabando) { detenerGrabacion(); return }
        if (!cam.active) { avisar("La cámara no está encendida"); return }
        if (cfg.rapida) {
            if (!rapidaObj) { avisar(estadoPlugin !== "" ? estadoPlugin : "El plugin de cámara rápida no está listo"); return }
            rapidaObj.cuadrosCaptura = cfg.cuadrosCaptura
            rapidaObj.cuadrosVideo = cfg.cuadrosVideo
            rapidaObj.blancoYNegro = cfg.blancoYNegro
            rapidaObj.archivo = nombreArchivo("rapida")
            if (!rapidaObj.iniciar()) { avisar(rapidaObj.error); return }
            decir("Grabando en cámara rápida")
        } else {
            archivoNormal = nombreArchivo("video")
            grabador.outputLocation = "file://" + archivoNormal
            grabador.record()
            decir("Grabando")
        }
    }
    function detenerGrabacion() {
        if (grabandoRapida) rapidaObj.detener()
        if (grabandoNormal) grabador.stop()
    }
    function terminoVideo(archivo, error) {
        if (error !== "") { avisar("No se guardó: " + error); return }
        cfg.ultimoVideo = archivo
        avisar("Guardado en " + archivo)
    }

    // ---------------- En vivo (runik-stream-plugin + wsrun) ----------------
    property var t: null
    property bool pidiendoVivo: false       // está preparando la transmisión
    property string pasoVivo: ""
    readonly property bool enVivo: t !== null && t.activa
    function crearStream() {
        try {
            t = Qt.createQmlObject("import runik.Stream; Transmision { }", app)
            t.iniciada.connect(function () { app.pidiendoVivo = false; app.pasoVivo = ""; app.verControles = false; app.decir("En vivo") })
            t.terminada.connect(function (error) {
                app.pidiendoVivo = false; app.pasoVivo = ""; app.verControles = true
                app.avisar(error !== "" ? "Terminó la transmisión: " + error : "Transmisión terminada")
            })
            t.aviso.connect(function (texto) { app.avisar(texto) })
            if (pidiendoVivo) transmitir()
        } catch (e) {
            pidiendoVivo = false
            avisar("No se pudo crear la transmisión: " + e)
        }
    }

    Wsrun {
        id: pc
        servidor: cfg.jsonwss
        sala: cfg.sala
        clave: cfg.claveWsrun
        onListo: {
            buscador.detener()
            tEsperaPc.stop()
            if (app.pidiendoVivo && app.t && cfg.usarPc) app.pedirServidor()
        }
        onErrorChanged: if (error !== "" && app.pidiendoVivo && !buscador.buscando) app.pasoVivo = error
    }
    // Si la IP guardada no contesta en 5 segundos, se busca wsrun en toda la red
    Timer {
        id: tEsperaPc
        interval: 5000
        onTriggered: if (!pc.pcLista) app.buscarPc()
    }
    Buscador {
        id: buscador
        sala: cfg.sala !== "" ? cfg.sala : "wsrun"
        onEncontrado: (ip, host) => {
            cfg.jsonwss = "ws://" + ip + ":8765"          // queda guardada para la próxima vez
            cJson.text = cfg.jsonwss
            app.avisar("wsrun encontrado en " + ip + (host !== "" ? " (" + host + ")" : "") + ". La IP quedó guardada.")
            pc.activo = true
            pc.conectar()
        }
        onTerminado: (ok) => {
            if (ok) return
            app.avisar("No encontré wsrun en la red " + red + "2 a " + red + "254. ¿Está prendida la PC con jsonwss y wsrun?")
            if (app.pidiendoVivo) { app.pidiendoVivo = false; app.pasoVivo = "" }
        }
    }
    function buscarPc() {
        if (buscador.buscando || pc.pcLista) return
        buscador.buscar(pc.host)       // primero la IP guardada, después 2, 3, 4…
    }
    function conectarPc() {
        pc.activo = true
        if (cfg.jsonwss === "") { buscarPc(); return }
        pc.conectar()
        tEsperaPc.restart()
    }

    function transmitir() {
        if (enVivo) { t.detener(); return }
        if (pidiendoVivo && t) { pidiendoVivo = false; pasoVivo = ""; return }   // cancelar
        pidiendoVivo = true
        if (!t) {
            pasoVivo = "Cargando runik-stream-plugin…"
            if (typeof plugins === "undefined") { pidiendoVivo = false; avisar("Esta versión de Runik no carga plugins"); return }
            if (plugins.cargar("runik-stream-plugin")) crearStream()
            else plugins.instalar("runik-stream-plugin")
            return
        }
        if (!t.disponible) { pidiendoVivo = false; avisar("Hace falta Runik v1.12.19.1 o más nuevo para transmitir"); return }
        if (cfg.usarPc) {
            if (pc.pcLista) { pedirServidor(); return }
            pasoVivo = "Conectando con la PC…"
            if (!buscador.buscando) conectarPc()
        } else {
            empezarStream(cfg.rtmp)
        }
    }
    function pedirServidor() {
        tEsperaPc.stop()
        pasoVivo = "Arrancando el servidor RTMP en " + (pc.pcHost !== "" ? pc.pcHost : pc.host) + "…"
        pc.ejecutar(cfg.cmdIniciar, function (codigo, salida) {
            if (!app.pidiendoVivo) return
            if (codigo !== 0) {
                app.pidiendoVivo = false
                app.avisar("No arrancó el servidor RTMP: " + salida.trim())
                return
            }
            app.empezarStream("rtmp://" + pc.host + ":1935/live")
        })
    }
    function empezarStream(servidor) {
        pasoVivo = "Conectando a " + servidor + "…"
        t.servidor = servidor
        t.clave = cfg.claveStream
        t.ancho = 720
        t.alto = 1280
        if (!t.iniciar()) { pidiendoVivo = false; avisar(t.error) }
    }
    function comandoPc(cmd, texto) {
        if (!pc.activo) pc.activo = true
        pc.ejecutar(cmd.split("CLAVE").join(cfg.claveStream), function (codigo, salida) {
            app.avisar(salida.trim() !== "" ? salida.trim() : (texto + (codigo === 0 ? ": listo" : ": falló (" + codigo + ")")))
        })
    }

    Component.onCompleted: {
        pedirPermisos()
        if (hayPermiso) abrir()
        cargarPlugin()
        if (cfg.usarPc) conectarPc()      // la IP guardada, o la busca en la red
    }
    Connections { target: md; function onVideoInputsChanged() { if (!cam.active) app.abrir() } }
    // Si la app pasa a segundo plano o se cierra, Android corta la cámara: se termina la grabación
    // para que el .mp4 quede bien cerrado (si no, no se puede reproducir).
    Connections {
        target: Qt.application
        function onStateChanged() {
            if (Qt.application.state !== Qt.ApplicationActive && app.grabando && !app.enVivo) {
                app.detenerGrabacion()
                app.avisar("Grabación terminada: la app pasó a segundo plano")
            }
        }
    }
    Component.onDestruction: detenerGrabacion()

    // ================= Pantalla =================
    VideoOutput {
        id: vista
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
    }
    MouseArea {
        anchors.fill: parent
        onClicked: if (app.enVivo) app.verControles = !app.verControles
    }

    Text {   // sin cámara
        visible: !cam.active
        anchors.centerIn: parent
        width: parent.width * 0.85
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        color: "white"
        font.pixelSize: app.fs
        text: !app.hayPermiso ? "Hace falta el permiso de cámara.\nTocá aquí para pedirlo."
                              : (app.errorCam !== "" ? app.errorCam : "Abriendo la cámara… (" + app.paso + ")")
        MouseArea { anchors.fill: parent; onClicked: { app.pedirPermisos(); app.abrir() } }
    }

    // Indicador mientras graba o transmite (también con los controles escondidos)
    Rectangle {
        id: indicador
        visible: app.grabando || app.enVivo
        anchors { top: parent.top; horizontalCenter: parent.horizontalCenter; topMargin: app.fs * 0.6 }
        radius: height / 2
        color: app.cFondo
        width: tIndicador.width + app.fs * 2.4
        height: Math.max(app.fs * 2.2, tIndicador.height + app.fs * 0.6)
        Rectangle {
            id: punto
            width: app.fs * 0.8; height: width; radius: width / 2
            color: app.cRojo
            anchors { left: parent.left; leftMargin: app.fs * 0.7; verticalCenter: parent.verticalCenter }
            SequentialAnimation on opacity {
                loops: Animation.Infinite; running: indicador.visible
                NumberAnimation { to: 0.2; duration: 600 }
                NumberAnimation { to: 1; duration: 600 }
            }
        }
        Text {
            id: tIndicador
            anchors { left: punto.right; leftMargin: app.fs * 0.5; verticalCenter: parent.verticalCenter }
            width: Math.min(implicitWidth, app.width - app.fs * 4)
            wrapMode: Text.WordWrap
            color: "white"
            font.pixelSize: app.fs
            font.bold: true
            text: {
                let p = []
                if (app.enVivo) p.push((app.t.enVivo ? "EN VIVO " + app.reloj(app.t.segundos) : app.t.estado))
                if (app.grabandoNormal) p.push("REC " + app.reloj(grabador.duration / 1000))
                if (app.grabandoRapida) p.push("RÁPIDA " + app.reloj(app.rapidaObj.segundosReales) + " → "
                                               + app.rapidaObj.segundosVideo.toFixed(1) + " s")
                return p.join("  ·  ")
            }
        }
    }

    component Etiqueta: Text { width: parent ? parent.width : 100; wrapMode: Text.WordWrap; color: app.cVerde; font.pixelSize: app.fs * 0.85 }
    component Campo: TextField {
        width: parent ? parent.width : 100; font.pixelSize: app.fs * 0.9; color: "white"
        background: Rectangle { color: "#112211"; border.color: app.cVerde; radius: 4 }
    }

    // ---------- Controles ----------
    component Boton: Rectangle {
        id: b
        property string texto: ""
        property bool marcado: false
        property bool habilitado: true
        signal tocado()
        height: Math.max(app.fs * 2.6, tb.height + app.fs)
        width: Math.min(parent ? parent.width : app.width, Math.max(app.fs * 3, tb.implicitWidth + app.fs * 1.6))
        radius: app.fs * 0.5
        color: marcado ? app.cVerde : (ma.pressed ? "#335533" : "#aa000000")
        border.color: app.cVerde
        border.width: 2
        opacity: habilitado ? 1 : 0.4
        Text {
            id: tb
            anchors.centerIn: parent
            width: b.width - app.fs
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: b.texto
            color: b.marcado ? "black" : app.cVerde
            font.pixelSize: app.fs
            font.bold: true
        }
        MouseArea { id: ma; anchors.fill: parent; enabled: b.habilitado; onClicked: b.tocado() }
        Accessible.role: Accessible.Button
        Accessible.name: texto
        Accessible.onPressAction: if (habilitado) tocado()
    }

    Column {
        id: panel
        visible: app.verControles && !app.verAjustes && !app.verRapida && !reproductor.visible
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right; margins: app.fs * 0.8 }
        spacing: app.fs * 0.6

        Text {
            visible: app.pasoVivo !== "" || app.aviso !== "" || app.estadoPlugin !== "" || (buscador.buscando && app.pidiendoVivo)
            width: parent.width
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            color: "white"
            style: Text.Outline; styleColor: "black"
            font.pixelSize: app.fs * 0.9
            text: app.aviso !== "" ? app.aviso
                  : (buscador.buscando && (app.pidiendoVivo || app.verAjustes) ? app.textoBusqueda
                  : (app.pasoVivo !== "" ? app.pasoVivo : (app.rapida ? app.estadoPlugin : "")))
        }

        Boton {   // resumen de la cámara rápida: abre sus opciones
            visible: cfg.rapida && !app.grabando
            texto: "Rápida x" + app.velocidad.toFixed(app.velocidad < 10 ? 1 : 0) + (cfg.blancoYNegro ? " B/N" : "") + " · Cambiar"
            onTocado: app.verRapida = true
        }

        Flow {
            width: parent.width
            spacing: app.fs * 0.5
            Boton { texto: cfg.frontal ? "Frontal" : "Trasera"; habilitado: !app.grabando; onTocado: app.cambiarCamara() }
            Boton { texto: "Normal"; marcado: !cfg.rapida; habilitado: !app.grabando; onTocado: { cfg.rapida = false; app.decir("Velocidad normal") } }
            Boton { texto: "Rápida"; marcado: cfg.rapida; habilitado: !app.grabando; onTocado: { cfg.rapida = true; app.decir("Cámara rápida") } }
        }
        Flow {
            width: parent.width
            spacing: app.fs * 0.5
            Boton {
                texto: app.grabando ? "■ Detener" : "● Grabar"
                marcado: app.grabando
                onTocado: app.grabar()
            }
            Boton {
                texto: app.enVivo ? "■ Cortar vivo" : (app.pidiendoVivo ? "Cancelar" : "En vivo")
                marcado: app.enVivo
                onTocado: app.transmitir()
            }
            Boton { texto: "▶ Último"; habilitado: app.ultimoVideo !== "" && !app.grabando; onTocado: reproductor.abrir(app.ultimoVideo) }
            Boton { texto: "Ajustes"; onTocado: app.verAjustes = true }
        }
    }

    // ---------- Opciones de cámara rápida ----------
    Rectangle {
        visible: app.verRapida
        anchors.fill: parent
        color: "#ee000000"
        Flickable {
            anchors.fill: parent
            anchors.margins: app.fs * 0.6
            contentHeight: colRapida.height + app.fs * 2
            clip: true
            Column {
                id: colRapida
                width: parent.width
                spacing: app.fs * 0.4
                Text { text: "Cámara rápida"; color: "white"; font.pixelSize: app.fs * 1.2; font.bold: true }
                Text {
                    width: parent.width; wrapMode: Text.WordWrap
                    color: "white"; font.pixelSize: app.fs * 0.9
                    text: "Toma " + cfg.cuadrosCaptura + " cuadros por segundo y el video va a " + cfg.cuadrosVideo
                          + ": se ve " + app.velocidad.toFixed(app.velocidad < 10 ? 1 : 0) + " veces más rápido. 1 minuto grabado dura "
                          + (60 / app.velocidad).toFixed(1) + " s."
                }
                Text { text: "Cuadros por segundo que toma:"; color: app.cVerde; font.pixelSize: app.fs * 0.85 }
                Flow {
                    width: parent.width; spacing: app.fs * 0.4
                    Repeater {
                        model: [1, 2, 3, 5, 8, 12, 16]
                        Boton {
                            width: app.fs * 2.6; texto: String(modelData)
                            marcado: cfg.cuadrosCaptura === modelData
                            onTocado: { cfg.cuadrosCaptura = modelData; app.decir(modelData + " cuadros por segundo") }
                        }
                    }
                }
                Text { text: "Video a:"; color: app.cVerde; font.pixelSize: app.fs * 0.85 }
                Flow {
                    width: parent.width; spacing: app.fs * 0.4
                    Boton { texto: "24"; marcado: cfg.cuadrosVideo === 24; onTocado: cfg.cuadrosVideo = 24 }
                    Boton { texto: "30"; marcado: cfg.cuadrosVideo === 30; onTocado: cfg.cuadrosVideo = 30 }
                    Boton { texto: "Chaplin"; marcado: cfg.cuadrosCaptura === 12 && cfg.cuadrosVideo === 24 && cfg.blancoYNegro
                            onTocado: { cfg.cuadrosCaptura = 12; cfg.cuadrosVideo = 24; cfg.blancoYNegro = true; app.decir("Modo Chaplin") } }
                }
                Flow {
                    width: parent.width; spacing: app.fs * 0.4
                    Boton { texto: cfg.blancoYNegro ? "✓ Blanco y negro" : "Blanco y negro"; marcado: cfg.blancoYNegro
                            onTocado: cfg.blancoYNegro = !cfg.blancoYNegro }
                }
                Boton { texto: "Listo"; marcado: true; onTocado: app.verRapida = false }
            }
        }
    }

    // ---------- Reproductor del último video ----------
    Rectangle {
        id: reproductor
        visible: false
        anchors.fill: parent
        color: "black"
        function abrir(archivo) {
            visible = true
            player.source = "file://" + archivo
            player.play()
        }
        function cerrar() { player.stop(); player.source = ""; visible = false }
        MediaPlayer { id: player; videoOutput: vistaPlayer; audioOutput: AudioOutput {}
            loops: MediaPlayer.Infinite     // una cámara rápida corta dura menos de un segundo
            onErrorOccurred: function (e, texto) { app.avisar("No se pudo reproducir: " + texto) } }
        VideoOutput { id: vistaPlayer; anchors.fill: parent }
        MouseArea { anchors.fill: parent; onClicked: player.playbackState === MediaPlayer.PlayingState ? player.pause() : player.play() }
        Text {
            anchors { top: parent.top; left: parent.left; right: parent.right; margins: app.fs }
            wrapMode: Text.WrapAnywhere
            color: "white"; font.pixelSize: app.fs * 0.8
            text: app.ultimoVideo
        }
        Boton { anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; margins: app.fs * 2 }
                texto: "Cerrar"; onTocado: reproductor.cerrar() }
    }

    // ---------- Ajustes ----------
    Rectangle {
        visible: app.verAjustes
        anchors.fill: parent
        color: "#ee000000"
        Flickable {
            anchors.fill: parent
            anchors.margins: app.fs
            contentHeight: colAj.height + app.fs * 2
            clip: true
            Column {
                id: colAj
                width: parent.width
                spacing: app.fs * 0.5
                Text { text: "Ajustes · video-cap " + app.version; color: "white"; font.pixelSize: app.fs * 1.2; font.bold: true }
                Etiqueta { text: "Los videos se guardan en " + app.carpeta() }

                Text { text: "En vivo (RTMP)"; color: "white"; font.pixelSize: app.fs; font.bold: true; topPadding: app.fs * 0.5 }
                Flow {
                    width: colAj.width; spacing: app.fs * 0.5
                    Boton { texto: "Servidor en la PC (wsrun)"; marcado: cfg.usarPc; onTocado: cfg.usarPc = true }
                    Boton { texto: "Otro"; marcado: !cfg.usarPc; onTocado: cfg.usarPc = false }
                }
                Etiqueta { visible: cfg.usarPc; text: "jsonwss en la PC (ws://IP:8765 o solo la IP). Si está vacío o no contesta, video-cap la busca en la red y la guarda. El servidor RTMP se arranca en esa misma PC." }
                Campo { id: cJson; visible: cfg.usarPc; text: cfg.jsonwss; Accessible.name: "jsonwss" }
                Etiqueta { visible: cfg.usarPc; text: "Sala" }
                Campo { id: cSala; visible: cfg.usarPc; text: cfg.sala; Accessible.name: "Sala" }
                Etiqueta { visible: cfg.usarPc; text: "Clave de wsrun (en la PC: ./wsrun.sh clave)" }
                Campo { id: cClaveW; visible: cfg.usarPc; text: cfg.claveWsrun; echoMode: TextInput.Password; Accessible.name: "Clave de wsrun" }
                Etiqueta { visible: cfg.usarPc; text: "Comando para arrancar el servidor RTMP" }
                Campo { id: cCmd; visible: cfg.usarPc; text: cfg.cmdIniciar; Accessible.name: "Comando para arrancar el servidor" }
                Etiqueta { visible: !cfg.usarPc; text: "Servidor RTMP (rtmp:// o rtmps://)" }
                Campo { id: cRtmp; visible: !cfg.usarPc; text: cfg.rtmp; Accessible.name: "Servidor RTMP" }
                Etiqueta { text: "Clave de la transmisión" }
                Campo { id: cClaveS; text: cfg.claveStream; Accessible.name: "Clave de la transmisión" }
                Etiqueta {
                    visible: cfg.usarPc
                    text: (buscador.buscando ? app.textoBusqueda + "\n" : "")
                          + "Estado: " + (pc.pcLista ? "conectado a " + pc.pcHost + " (" + pc.host + ")" : (pc.conectado ? "jsonwss sí, wsrun no contesta" : "sin conexión"))
                          + (pc.error !== "" && !pc.pcLista ? " · " + pc.error : "")
                          + "\nVer el vivo: rtmp://" + pc.host + ":1935/live/" + cfg.claveStream
                }
                Flow {
                    visible: cfg.usarPc
                    width: colAj.width; spacing: app.fs * 0.5
                    Boton { texto: "Probar conexión"; onTocado: { app.guardarAjustes(); app.conectarPc() } }
                    Boton { texto: buscador.buscando ? "Detener búsqueda" : "Buscar wsrun"
                            onTocado: { if (buscador.buscando) buscador.detener(); else { app.guardarAjustes(); pc.activo = true; buscador.buscar(pc.host) } } }
                    Boton { texto: "Ver en la PC (ffplay)"; habilitado: pc.pcLista; onTocado: app.comandoPc(cfg.cmdVer, "ffplay") }
                    Boton { texto: "Apagar servidor"; habilitado: pc.pcLista; onTocado: app.comandoPc(cfg.cmdApagar, "Apagar") }
                }
                Flow {
                    width: colAj.width; spacing: app.fs * 0.5
                    topPadding: app.fs
                    Boton { texto: "Guardar"; marcado: true; onTocado: { app.guardarAjustes(); app.verAjustes = false } }
                    Boton { texto: "Cancelar"; onTocado: app.verAjustes = false }
                }
            }
        }
    }
    function guardarAjustes() {
        cfg.jsonwss = cJson.text.trim()
        cfg.sala = cSala.text.trim()
        cfg.claveWsrun = cClaveW.text.trim()
        cfg.cmdIniciar = cCmd.text.trim()
        cfg.rtmp = cRtmp.text.trim()
        cfg.claveStream = cClaveS.text.trim()
    }
}

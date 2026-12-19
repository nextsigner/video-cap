import QtQuick
import QtWebSockets

// Cliente de wsrun (https://github.com/nextsigner/wsrun), el mismo protocolo que wsrungui:
//
//   video-cap (celular) ──JSON──> jsonwss (sala "wsrun") ──JSON──> wsrun (PC) ──> bash
//
// Sirve para pedirle a la PC (la Mac Mini) que arranque el servidor RTMP antes de transmitir.
// Cada orden va firmada: md5(clave|nonce|id|comando). La clave nunca viaja.

Item {
    id: r

    property string servidor: ""        // ws://IP:8765 o solo la IP
    property string sala: "wsrun"
    property string clave: ""
    property bool activo: false         // conectarse (y reconectarse) a jsonwss

    readonly property bool conectado: ws.status === WebSocket.Open
    property bool pcLista: false        // wsrun contestó
    property string pcHost: ""
    property string error: ""
    property string nonce: ""
    property var pendientes: ({})       // id -> {salida, alTerminar}

    // IP o nombre de la PC donde corre jsonwss (y wsrun): ahí va a estar el servidor RTMP
    readonly property string host: {
        let s = servidor.trim().replace(/^wss?:\/\//, "")
        s = s.split("/")[0]
        return s.replace(/:\d+$/, "")
    }

    signal salida(string texto)
    signal listo()                      // wsrun contestó por primera vez

    function urlSala() {
        let s = servidor.trim().replace(/\/+$/, "")
        if (s === "") return ""
        if (s.indexOf("ws://") !== 0 && s.indexOf("wss://") !== 0) s = "ws://" + s
        if (!/:\d+$/.test(s)) s += ":8765"
        let sl = sala.trim().replace(/^\/+/, "")
        return s + "/" + (sl !== "" ? sl : "wsrun")
    }
    function conectar() {
        let u = urlSala()
        if (u === "") { error = "Falta la IP de la PC con jsonwss (Ajustes)"; return }
        ws.active = false
        ws.url = u
        ws.active = true
    }
    function enviar(obj) {
        if (!conectado) return false
        ws.sendTextMessage(JSON.stringify(obj))
        return true
    }
    function firmar(partes) { return Qt.md5([clave.trim(), nonce].concat(partes).join("|")) }
    function nuevoId() { return Date.now().toString(36) + Math.floor(Math.random() * 1e9).toString(36) }

    // Ejecuta un comando en la PC. alTerminar(codigo, salida): codigo -1000 = no se pudo enviar.
    function ejecutar(cmd, alTerminar) {
        let falla = ""
        if (!conectado) falla = "Sin conexión con jsonwss (" + urlSala() + ")"
        else if (!pcLista) falla = "wsrun no responde: ¿está corriendo en la PC?"
        else if (clave.trim() === "") falla = "Falta la clave de wsrun (Ajustes)"
        if (falla !== "") {
            error = falla
            if (alTerminar) alTerminar(-1000, falla)
            return false
        }
        let id = nuevoId()
        let p = pendientes
        p[id] = { salida: "", alTerminar: alTerminar }
        pendientes = p
        return enviar({ wsrungui: "ejecutar", id: id, cmd: cmd, firma: firmar([id, cmd]) })
    }

    WebSocket {
        id: ws
        active: false
        onStatusChanged: {
            if (status === WebSocket.Open) {
                r.error = ""
                r.enviar({ wsrungui: "hola" })
            } else if (status === WebSocket.Error) {
                r.error = "No se pudo conectar a jsonwss: " + errorString
                r.pcLista = false
            } else if (status === WebSocket.Closed) {
                r.pcLista = false
            }
        }
        onTextMessageReceived: (msg) => r.recibir(msg)
    }
    Timer {         // reconexión
        interval: 3000
        repeat: true
        running: r.activo && r.servidor.trim() !== "" && !r.conectado && ws.status !== WebSocket.Connecting
        onTriggered: r.conectar()
    }
    Timer {         // si wsrun no contesta, lo vuelve a llamar
        interval: 4000
        repeat: true
        running: r.activo && r.conectado && !r.pcLista
        onTriggered: r.enviar({ wsrungui: "hola" })
    }
    onActivoChanged: if (activo) conectar(); else ws.active = false

    function recibir(msg) {
        let o
        try { o = JSON.parse(msg) } catch (e) { return }
        if (!o || typeof o !== "object") return
        if (o.jsonwss !== undefined) {
            if (o.jsonwss === "clientes" && o.clientes <= 1) pcLista = false
            return
        }
        if (o.wsrun === undefined) return
        let p = pendientes[o.id]
        switch (o.wsrun) {
        case "estado": {
            let nueva = !pcLista
            nonce = String(o.nonce || "")
            pcHost = String(o.host || "")
            pcLista = true
            if (nueva) listo()
            break
        }
        case "salida":
            if (p) { p.salida += String(o.texto || ""); salida(String(o.texto || "")) }
            break
        case "fin":
            if (p) {
                let pp = pendientes; delete pp[o.id]; pendientes = pp
                if (p.alTerminar) p.alTerminar(Number(o.codigo), p.salida)
            }
            break
        case "error":
            if (p) {
                let pp = pendientes; delete pp[o.id]; pendientes = pp
                error = String(o.detalle || "Error de wsrun")
                if (p.alTerminar) p.alTerminar(-1001, error)
            }
            break
        }
    }
}

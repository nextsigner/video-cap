import QtQuick
import QtWebSockets

// Busca wsrun en la red local, IP por IP: 192.168.1.2, 192.168.1.3, 192.168.1.4…
// En cada una se conecta a jsonwss (ws://IP:8765/wsrun), manda {"wsrungui":"hola"} y espera que wsrun
// conteste {"wsrun":"estado"}. Que el puerto esté abierto no alcanza: tiene que contestar wsrun.
// Prueba varias a la vez (en orden) para que toda la red tarde unos segundos y no minutos.

Item {
    id: r

    property int puerto: 8765
    property string sala: "wsrun"
    property int simultaneas: 24        // conexiones a la vez
    property int espera: 2500           // ms por IP

    property bool buscando: false
    property int probadas: 0
    property int total: 0
    property string red: ""             // "192.168.1."
    property string actual: ""          // la última IP que empezó a probar

    signal encontrado(string ip, string host)
    signal terminado(bool ok)

    property var cola: []
    property var activos: []

    // La red del celular: los tres primeros números de su IP (por ejemplo "192.168.1.")
    function redLocal() {
        let ips = []
        try { if (typeof unik !== "undefined") ips = unik.getLocalIps() } catch (e) { }
        for (let i = 0; i < ips.length; i++) {
            let ip = String(ips[i])
            if (/^(192\.168|10\.|172\.(1[6-9]|2\d|3[01]))/.test(ip)) return { red: ip.substring(0, ip.lastIndexOf(".") + 1), propia: ip }
        }
        return { red: "192.168.1.", propia: "" }
    }

    // primero: IP para probar antes que las demás (la guardada), o ""
    function buscar(primero) {
        detener()
        let rl = redLocal()
        red = rl.red
        let c = []
        if (primero !== "") c.push(primero)
        for (let n = 2; n <= 254; n++) {
            let ip = red + n
            if (ip !== rl.propia && ip !== primero) c.push(ip)
        }
        cola = c
        total = c.length
        probadas = 0
        buscando = true
        siguiente()
    }

    function detener() {
        buscando = false
        cola = []
        let a = activos
        activos = []
        for (let i = 0; i < a.length; i++) cerrar(a[i])
    }

    function siguiente() {
        if (!buscando) return
        while (activos.length < simultaneas && cola.length > 0) {
            let ip = cola.shift()
            actual = ip
            let ws = compWs.createObject(r, { ip: ip, inicio: Date.now() })
            if (!ws) { probadas++; continue }
            activos.push(ws)
            ws.url = "ws://" + ip + ":" + puerto + "/" + sala
            ws.active = true
        }
        if (activos.length === 0 && cola.length === 0) {
            buscando = false
            terminado(false)
        }
    }

    function cerrar(ws) {
        if (!ws || ws.cerrado) return
        ws.cerrado = true
        ws.active = false
        ws.destroy(100)
    }
    function listo(ws) {        // terminó de probar esa IP, sin wsrun
        if (ws.cerrado) return
        activos = activos.filter(w => w !== ws)
        cerrar(ws)
        probadas++
        siguiente()
    }

    Component {
        id: compWs
        WebSocket {
            id: w
            property string ip: ""
            property double inicio: 0
            property bool cerrado: false
            active: false
            onStatusChanged: {
                if (cerrado) return
                if (status === WebSocket.Open) sendTextMessage(JSON.stringify({ wsrungui: "hola" }))
                else if (status === WebSocket.Error || status === WebSocket.Closed) r.listo(w)
            }
            onTextMessageReceived: (msg) => {
                if (cerrado || !r.buscando) return
                let o
                try { o = JSON.parse(msg) } catch (e) { return }
                if (o && o.wsrun === "estado") {
                    let host = String(o.host || "")
                    r.detener()
                    r.encontrado(w.ip, host)
                    r.terminado(true)
                }
            }
        }
    }

    Timer {     // corta las IP que no contestan a tiempo
        interval: 250
        repeat: true
        running: r.buscando
        onTriggered: {
            let ahora = Date.now()
            let a = r.activos.slice()
            for (let i = 0; i < a.length; i++)
                if (ahora - a[i].inicio > r.espera) r.listo(a[i])
        }
    }
}

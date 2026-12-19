#include "camararapida.h"

#include <QDebug>
#include <QImage>
#include <QMediaFormat>
#include <QUrl>
#include <QVideoFrame>
#include <QVideoFrameFormat>
#include <QVideoFrameInput>

#ifdef Q_OS_ANDROID
#include <android/log.h>
#endif

// Runik manda los mensajes de Qt a stderr, que en Android no se ve: esto va a logcat ("video-cap")
namespace {
struct Diag
{
    QString texto;
    QDebug d{&texto};
    ~Diag()
    {
#ifdef Q_OS_ANDROID
        __android_log_write(ANDROID_LOG_WARN, "video-cap", texto.toUtf8().constData());
#else
        qWarning().noquote() << "video-cap:" << texto;
#endif
    }
};
}
#define diag() Diag().d


CamaraRapida::CamaraRapida(QObject *parent)
    : QObject(parent)
{
    m_timer.setTimerType(Qt::PreciseTimer);
    connect(&m_timer, &QTimer::timeout, this, &CamaraRapida::tomar);
}

CamaraRapida::~CamaraRapida()
{
    if (m_grabador)
        m_grabador->stop();
    cerrar();
}

void CamaraRapida::setVideoSink(QVideoSink *s)
{
    if (m_sink == s)
        return;
    m_sink = s;
    emit videoSinkChanged();
}

void CamaraRapida::ponerError(const QString &e)
{
    if (m_error == e)
        return;
    m_error = e;
    emit errorChanged();
}

bool CamaraRapida::iniciar()
{
    if (m_grabando)
        return true;
    ponerError(QString());
    if (!m_sink) {
        ponerError(QStringLiteral("Falta videoSink: el VideoOutput que muestra la cámara"));
        return false;
    }
    if (m_archivo.isEmpty()) {
        ponerError(QStringLiteral("Falta el archivo donde guardar el video"));
        return false;
    }
    if (m_cuadrosCaptura <= 0 || m_cuadrosVideo <= 0) {
        ponerError(QStringLiteral("Los cuadros por segundo tienen que ser mayores que cero"));
        return false;
    }
    const QVideoFrame primero = m_sink->videoFrame();
    diag() << "iniciar" << m_archivo << primero.isValid() << primero.pixelFormat() << primero.handleType() << primero.size();
    if (!primero.isValid()) {
        ponerError(QStringLiteral("La cámara todavía no muestra imagen"));
        return false;
    }

    // Tamaño del video: el de la cámara (ya girado), achicado a ladoMaximo y con lados pares
    QSize t = primero.toImage().size();
    if (t.isEmpty()) {
        ponerError(QStringLiteral("No se pudo leer la imagen de la cámara"));
        return false;
    }
    if (m_ladoMaximo > 0 && qMax(t.width(), t.height()) > m_ladoMaximo)
        t.scale(m_ladoMaximo, m_ladoMaximo, Qt::KeepAspectRatio);
    m_tam = QSize(t.width() & ~1, t.height() & ~1);

    QVideoFrameFormat formato(m_tam, QVideoFrameFormat::Format_RGBX8888);
    formato.setStreamFrameRate(m_cuadrosVideo);

    m_sesion = new QMediaCaptureSession(this);
    m_entrada = new QVideoFrameInput(formato, this);
    m_grabador = new QMediaRecorder(this);
    m_sesion->setVideoFrameInput(m_entrada);
    m_sesion->setRecorder(m_grabador);

    QMediaFormat mf(QMediaFormat::MPEG4);
    mf.setVideoCodec(QMediaFormat::VideoCodec::H264);
    m_grabador->setMediaFormat(mf);
    m_grabador->setVideoResolution(m_tam);
    m_grabador->setVideoFrameRate(m_cuadrosVideo);
    m_grabador->setQuality(QMediaRecorder::HighQuality);
    m_grabador->setOutputLocation(QUrl::fromLocalFile(m_archivo));
    // Necesario en Qt 6.11: el codificador solo recalcula si acepta cuadros cuando recibe uno, se
    // pausa o cambia autoStop. Sin esto, una entrada de cuadros recién creada nunca queda lista.
    // (Con autoStop, un QVideoFrame vacío también terminaría la grabación; acá se usa stop().)
    m_grabador->setAutoStop(true);

    connect(m_entrada, &QVideoFrameInput::readyToSendVideoFrame, this, [this] {
        m_listo = true;
        diag() << "listo para cuadros";
    });
    connect(m_grabador, &QMediaRecorder::errorOccurred, this,
            [this](QMediaRecorder::Error e, const QString &texto) {
                diag() << "error del grabador" << e << texto;
                ponerError(texto.isEmpty() ? QStringLiteral("Error al grabar") : texto);
                const bool estaba = m_grabando;
                m_timer.stop();
                cerrar();
                if (estaba)
                    emit terminado(QString(), m_error);
            });
    connect(m_grabador, &QMediaRecorder::recorderStateChanged, this,
            [this](QMediaRecorder::RecorderState s) {
                diag() << "estado del grabador" << s;
                if (s != QMediaRecorder::StoppedState || !m_grabando)
                    return;
                QString archivo = m_grabador->actualLocation().toLocalFile();
                if (archivo.isEmpty())
                    archivo = m_archivo;
                cerrar();
                emit terminado(archivo, QString());
            });

    m_cuadros = 0;
    m_segundosReales = 0;
    m_listo = true;
    m_grabando = true;
    m_grabador->record();
    diag() << "record()" << m_tam << m_grabador->recorderState() << m_grabador->error() << m_grabador->errorString();
    m_reloj.start();
    m_timer.start(qMax(1, int(1000.0 / m_cuadrosCaptura)));
    emit estadoChanged();
    emit cuadrosChanged();
    tomar();
    return true;
}

void CamaraRapida::tomar()
{
    if (!m_grabando || !m_entrada || !m_sink) {
        diag() << "tomar: falta algo" << m_grabando << (m_entrada != nullptr) << (m_sink != nullptr);
        return;
    }
    const QVideoFrame f = m_sink->videoFrame();
    if (!f.isValid()) {
        diag() << "cuadro inválido";
        return;
    }
    QImage img = f.toImage();              // ya aplica el giro y el espejo de la cámara
    if (img.isNull()) {
        diag() << "toImage vacío" << f.pixelFormat() << f.handleType();
        return;
    }
    if (img.size() != m_tam)
        img = img.scaled(m_tam, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    if (m_byn)
        img = img.convertToFormat(QImage::Format_Grayscale8);
    img = img.convertToFormat(QImage::Format_RGBX8888);

    QVideoFrame cuadro(img);
    // El tiempo de cada cuadro es el del video, no el real: eso lo acelera
    const qint64 us = 1000000 / m_cuadrosVideo;
    cuadro.setStartTime(qint64(m_cuadros) * us);
    cuadro.setEndTime(qint64(m_cuadros + 1) * us);
    if (!m_entrada->sendVideoFrame(cuadro)) {
        diag() << "cuadro salteado: el grabador no está listo";
        m_listo = false;                   // el grabador está ocupado: este cuadro se saltea
        return;
    }
    ++m_cuadros;
    if (m_cuadros <= 3 || m_cuadros % 30 == 0)
        diag() << "cuadro" << m_cuadros << img.size();
    emit cuadrosChanged();
}

void CamaraRapida::detener()
{
    if (!m_grabando)
        return;
    m_timer.stop();
    m_segundosReales = int(m_reloj.elapsed() / 1000);
    if (m_cuadros == 0) {
        cerrar();
        ponerError(QStringLiteral("No se grabó ningún cuadro"));
        emit terminado(QString(), m_error);
        return;
    }
    m_grabador->stop();   // termina en recorderStateChanged(StoppedState)
}

void CamaraRapida::cerrar()
{
    const bool estaba = m_grabando;
    m_grabando = false;
    m_listo = false;
    if (m_grabador) {
        m_grabador->disconnect(this);
        m_grabador->deleteLater();
        m_grabador = nullptr;
    }
    if (m_entrada) {
        m_entrada->disconnect(this);
        m_entrada->deleteLater();
        m_entrada = nullptr;
    }
    if (m_sesion) {
        m_sesion->deleteLater();
        m_sesion = nullptr;
    }
    if (estaba)
        emit estadoChanged();
}

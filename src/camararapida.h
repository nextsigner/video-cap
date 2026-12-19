#ifndef VIDEOCAP_CAMARARAPIDA_H
#define VIDEOCAP_CAMARARAPIDA_H

#include <QElapsedTimer>
#include <QMediaCaptureSession>
#include <QMediaRecorder>
#include <QObject>
#include <QPointer>
#include <QSize>
#include <QTimer>
#include <QVideoSink>

class QVideoFrameInput;

// Graba en "cámara rápida", como las películas de Chaplin: toma pocos cuadros por segundo de la
// cámara (cuadrosCaptura) y los guarda en un video que se reproduce a cuadrosVideo por segundo.
// Con 3 y 30, un minuto grabado dura 6 segundos (x10).
//
// Toma los cuadros del VideoOutput que ya muestra la cámara en QML (videoSink), así que no abre la
// cámara otra vez. El video se arma con QMediaRecorder + QVideoFrameInput, poniendo a cada cuadro
// su propio tiempo: por eso se ve acelerado.
class CamaraRapida : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVideoSink *videoSink READ videoSink WRITE setVideoSink NOTIFY videoSinkChanged)
    Q_PROPERTY(qreal cuadrosCaptura MEMBER m_cuadrosCaptura NOTIFY ajustesChanged)
    Q_PROPERTY(int cuadrosVideo MEMBER m_cuadrosVideo NOTIFY ajustesChanged)
    Q_PROPERTY(int ladoMaximo MEMBER m_ladoMaximo NOTIFY ajustesChanged)
    Q_PROPERTY(bool blancoYNegro MEMBER m_byn NOTIFY ajustesChanged)
    Q_PROPERTY(QString archivo MEMBER m_archivo NOTIFY ajustesChanged)
    Q_PROPERTY(bool grabando READ grabando NOTIFY estadoChanged)
    Q_PROPERTY(int cuadros READ cuadros NOTIFY cuadrosChanged)
    Q_PROPERTY(qreal segundosVideo READ segundosVideo NOTIFY cuadrosChanged)
    Q_PROPERTY(int segundosReales READ segundosReales NOTIFY cuadrosChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    Q_PROPERTY(QString version READ version CONSTANT)

public:
    explicit CamaraRapida(QObject *parent = nullptr);
    ~CamaraRapida() override;

    QVideoSink *videoSink() const { return m_sink; }
    void setVideoSink(QVideoSink *s);
    bool grabando() const { return m_grabando; }
    int cuadros() const { return m_cuadros; }
    qreal segundosVideo() const { return m_cuadrosVideo > 0 ? qreal(m_cuadros) / m_cuadrosVideo : 0; }
    int segundosReales() const { return m_grabando ? int(m_reloj.elapsed() / 1000) : m_segundosReales; }
    QString error() const { return m_error; }
    QString version() const { return QStringLiteral("1.0.0"); }

    Q_INVOKABLE bool iniciar();
    Q_INVOKABLE void detener();

signals:
    void videoSinkChanged();
    void ajustesChanged();
    void estadoChanged();
    void cuadrosChanged();
    void errorChanged();
    void terminado(const QString &archivo, const QString &error);   // error vacío si salió bien

private:
    void tomar();
    void ponerError(const QString &e);
    void cerrar();

    QPointer<QVideoSink> m_sink;
    qreal m_cuadrosCaptura = 3;
    int m_cuadrosVideo = 30;
    int m_ladoMaximo = 1280;
    bool m_byn = false;
    QString m_archivo;

    QMediaCaptureSession *m_sesion = nullptr;
    QVideoFrameInput *m_entrada = nullptr;
    QMediaRecorder *m_grabador = nullptr;
    QTimer m_timer;
    QElapsedTimer m_reloj;
    QSize m_tam;
    bool m_grabando = false;
    bool m_listo = false;        // el grabador acepta cuadros
    int m_cuadros = 0;
    int m_segundosReales = 0;
    QString m_error;
};

#endif // VIDEOCAP_CAMARARAPIDA_H

#ifndef VIDEOCAP_PLUGIN_H
#define VIDEOCAP_PLUGIN_H

#include <QObject>
#include <QtPlugin>

// Puerta de entrada del plugin. Runik (plugins.cpp) carga la librería con
// QPluginLoader y llama a registrar(), que deja disponible en QML:
//     import runik.VideoCap
class VideoCapPlugin : public QObject
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID "org.unikode.runik.Plugin/1.0" FILE "../plugin.json")

public:
    Q_INVOKABLE bool registrar();
};

#endif // VIDEOCAP_PLUGIN_H

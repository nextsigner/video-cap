# Plugin de video-cap: grabación en cámara rápida (se carga en tiempo de ejecución en Runik).
# Compilar con el mismo Qt que Runik (6.11.1): sh compilar.sh. Ver README.md
TEMPLATE = lib
CONFIG += plugin c++17 hide_symbols release
CONFIG -= debug debug_and_release
QT = core gui qml multimedia
TARGET = videocap

HEADERS += src/camararapida.h src/plugin.h
SOURCES += src/camararapida.cpp src/plugin.cpp
OTHER_FILES += plugin.json README.md compilar.sh main.qml

android {
    # Páginas de 16k (Android 15/16), igual que Runik
    QMAKE_LFLAGS += -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384
}

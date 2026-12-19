#include "plugin.h"
#include "camararapida.h"
#include <qqml.h>

bool VideoCapPlugin::registrar()
{
    return qmlRegisterType<CamaraRapida>("runik.VideoCap", 1, 0, "CamaraRapida") >= 0;
}

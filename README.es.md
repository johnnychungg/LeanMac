<div align="center">

<img src="Docs/images/icon.png" alt="Icono de LeanMac" width="112">

# LeanMac

**Cuidado de la batería, monitorización del sistema y herramientas para el Mac de cada día en una sola app de la barra de menús.**

Una app nativa y de código abierto para Mac con Apple Silicon. Controla la carga, mira qué está haciendo tu Mac, organiza ventanas, ajusta tus pantallas y limpia archivos desde un único panel.

[**Descargar para macOS**](https://github.com/johnnychungg/LeanMac/releases/latest) · [Funciones](#funciones) · [Atajos](#atajos-de-teclado) · [Instalación](#instalación) · [Compilar desde el código fuente](#compilar-desde-el-código-fuente)

[![Apple Silicon · macOS 14+](https://img.shields.io/badge/macOS-Apple%20Silicon%20·%2014%2B-black?style=flat-square&logo=apple)](#instalación)
[![GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-blue?style=flat-square)](LICENSE)

[English](README.md) · [Tiếng Việt](README.vi.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [简体中文](README.zh-Hans.md) · **Español**

<br>

<img src="Docs/images/overview.png" alt="Resumen: mosaicos de batería, CPU, RAM, temperatura y pantallas" width="260">&nbsp;
<img src="Docs/images/tools.png" alt="Herramientas: mosaicos de Mantener activo y de funciones de ventanas" width="260">&nbsp;
<img src="Docs/images/monitor.png" alt="Monitor de hardware: mosaicos de CPU, RAM, GPU, batería, SSD, ventilador y red" width="260">

</div>

*Esto es una traducción. El README en inglés es la versión de referencia y puede estar más actualizado.*

## De un vistazo

LeanMac vive en la barra de menús y abre un único panel con cuatro pestañas:

| Pestaña | Qué encuentras en ella |
| --- | --- |
| **Resumen** | Batería, CPU, RAM y temperatura en mosaicos, Mantener activo y capturas de pantalla con un clic, y tus pantallas |
| **Hardware** | **Batería**: cuidado y límites de carga · **Pantallas**: brillo, resolución y ajuste · **Monitor**: lecturas y sensores en tiempo real |
| **Herramientas** | **Utilidades** (Mantener activo, herramientas de ventanas, Cortar y pegar en el Finder, Reducir efectos) · Elementos de **Inicio** · **Procesos** por consumo de energía |
| **Limpiador** | **Basura** · **Desinstalar** apps con sus restos · **Archivos grandes** |

Está escrita en Swift, es gratuita y de código abierto, sin cuenta, anuncios ni suscripción. Todas las funciones son opcionales: activa lo que necesites y concede los permisos sobre la marcha.

## Funciones

### 🔋 Batería

- **Límite de carga.** Fija el mismo límite del 80–100% que **Ajustes del Sistema → Batería** en los Mac compatibles. macOS lo aplica incluso con LeanMac cerrado y no hace falta el asistente. En otro hardware compatible, LeanMac gestiona la carga mediante su asistente SMC opcional.
- **Mantener cerca de un nivel.** Elige entre el 50 y el 70% en pasos de cinco puntos en los Mac compatibles con el asistente. LeanMac puede descargar la batería estando enchufado para llegar al rango. macOS retoma el control cuando el Mac entra en reposo o LeanMac se cierra.
- **Volver al límite tras una carga completa.** Cuando macOS termina una recalibración del indicador al 100%, LeanMac funciona con batería hasta volver a alcanzar el límite. Requiere el asistente.
- **Recarga temporal al 100%.** Carga al máximo una vez, para un viaje, y luego vuelve al límite (limitador gestionado por LeanMac).
- **Calibración.** Ejecútala ahora o automáticamente cada 30, 45 o 60 días: descarga hasta el 20%, carga al 100%, reposo de 15 minutos y vuelta a tu límite de carga. Con el asistente, LeanMac hace todo el ciclo estando enchufado; si no, te avisa de cuándo desenchufar y volver a conectar.
- **Mantener activo con la tapa cerrada.** Mantén el Mac en marcha con la tapa cerrada, para usar una pantalla externa o una descarga larga. También bloquea el reposo por inactividad. Se desactiva solo al 10% de batería, cuando LeanMac se cierra o falla, y en unos 10 segundos tras desenchufar si lo limitas a la alimentación por adaptador (un corte momentáneo del dock normalmente no lo desactiva). Requiere el asistente. Si se desactiva con la tapa ya cerrada y con batería, el Mac entra en reposo. No lleves un Mac cerrado en una bolsa mientras está encendido.
- **Sleep Guard.** Desactiva el Bluetooth al cerrar la tapa para evitar el Dark Wake y el calor en segundo plano, lo restaura al despertar y te informa de cuánta batería se gastó durante el reposo (se omiten los reposos de menos de 5 minutos).
- **Detalles e historial.** Salud y desgaste a partir de la capacidad que macOS registra a diario para la batería, comparada con la capacidad de diseño (más estable que una lectura en vivo; Ajustes del Sistema puede mostrar otro porcentaje), capacidad de diseño y actual en mAh, número de ciclos, temperatura, potencia del adaptador, tiempo restante y un historial de carga paginado que puedes borrar.
- **Alertas.** Notificaciones de batería baja (20% y 10%), de batería a más de 38 °C, de una pantalla externa en uso con batería (una vez cada vez que desenchufas) y de una app que mantiene el Mac despierto con batería cuando la pantalla lleva 10 minutos apagada.

### 🖥️ Pantallas

- **Brillo para cada pantalla.** Las pantallas integradas y externas tienen su propio control deslizante. ⌘F1 / ⌘F2 cambian la pantalla bajo el puntero y muestran un indicador en pantalla.
- **Resolución y frecuencia de actualización.** Elige modos HiDPI o nativos y cualquier frecuencia de actualización que admita macOS. Un cambio que no confirmes se revierte a los 15 segundos.
- **Ajuste de pantallas.** Analiza todas las pantallas conectadas e iguala su tamaño de interfaz y frecuencia de actualización en un solo paso, con la misma red de seguridad de confirmar o revertir.

<p align="center"><img src="Docs/images/displays.png" alt="Hardware → Pantallas: brillo, resolución, frecuencia de actualización y Ajuste de pantallas" width="240"></p>

### 📊 Monitor

- **Mosaicos en tiempo real.** Uso y temperatura de la CPU, presión de RAM (ⓘ explica cómo se estima) con la temperatura de la RAM o la memoria usada / total, GPU, batería, espacio del SSD, velocidad del ventilador y subida/bajada de red. Cada mosaico tiene un gráfico: la actividad reciente como línea y los niveles como barra.
- **El calor de un vistazo.** Estado térmico, limitación de rendimiento y el punto más caliente. **Ver todos los sensores** abre una lista con búsqueda de todos los sensores de temperatura.
- **Lecturas en la barra de menús.** Muestra solo el icono, un preajuste compacto o un conjunto personalizado de lecturas junto al icono de LeanMac.

### 🪟 Ventanas, capturas de pantalla y utilidades

- **Ajuste de ventanas.** Mitades, esquinas, maximizar, centrar y restaurar con el teclado, y mover ventanas a la pantalla siguiente o anterior. Consulta [Atajos de teclado](#atajos-de-teclado).
- **Selector de ventanas.** ⌘Tab muestra miniaturas en directo, incluidas las ventanas minimizadas. Usa las flechas para moverte por la cuadrícula, **W** para cerrar una ventana, **Q** para salir de su app y **Esc** para cancelar. Puede mostrar solo las ventanas de la pantalla actual.
- **Capturas con anotaciones.** Pulsa ⌘⇧4 o F4, arrastra un área (mantén pulsada la barra espaciadora para moverla, Tab para cambiar de pantalla) y añade flechas, rectángulos, trazos de lápiz o rotulador y texto, pixela o tacha. Copia con ⌘C, guarda en `Downloads/Screenshots` con ⌘S y deshaz con ⌘Z.
- **Cortar y pegar en el Finder.** ⌘X y luego ⌘V mueve archivos en el Finder. Esc cancela.
- **Mantener activo.** Durante 15 minutos, 30 minutos, 1 o 2 horas, o indefinidamente, desde Resumen o Herramientas.
- **Reducir efectos.** Un solo interruptor para Reducir movimiento, Reducir transparencia y animaciones de ventana más ligeras. Al desactivarlo se restauran tus ajustes anteriores.
- **Elementos de inicio.** Consulta y desactiva Launch Agents de terceros, muestra opcionalmente los elementos de Apple o ve directamente a los ítems de inicio de sesión de macOS.
- **Procesos.** Las apps que más energía consumen ahora mismo, con un botón para salir de ellas.
- **Aviso de Secure Input.** Si una app bloquea los atajos de teclado con Secure Input, LeanMac te dice cuál es para que sepas de qué app salir.

### 🧹 Limpiador

- **Basura.** Cachés de apps, registros e informes de fallos, la Papelera y DerivedData de Xcode cuando existe. Un **≥** delante del tamaño de la Papelera significa que el Finder solo pudo medir algunos elementos. Si seleccionas la Papelera, la limpieza es permanente: se vacía toda la Papelera, o solo se eliminan los elementos de la Papelera que elijas, y las cachés o registros seleccionados con ella también se eliminan.
- **Desinstalar.** Busca entre tus apps; cada fila muestra el tamaño de la app más sus archivos asociados. LeanMac sale de la app si está abierta, mueve ambos a la Papelera y quita la app del Dock. Los contenedores protegidos por macOS y las coincidencias dudosas se quedan donde están, y los elementos que no se pueden mover se pueden mostrar en el Finder.
- **Archivos grandes.** Encuentra archivos por encima del tamaño que elijas en tus carpetas personales y mueve a la Papelera los que selecciones.

Todo lo demás va a la Papelera, así que se puede recuperar.

### 🎨 Aspecto

- **Diseño Bento.** Mosaicos de cristal de distintos tamaños sobre un suave resplandor verde. El color tiene significado: los gráficos son verdes y un mosaico solo pasa a ámbar, naranja o rojo cuando su lectura es anormal. Las lecturas grandes usan cifras redondeadas de ancho fijo.
- **Barra de pestañas flotante.** Una barra en forma de píldora con un indicador deslizante cambia de pestaña. El contenido se desvanece por encima de ella en lugar de desplazarse por debajo.
- **A la medida de tu pantalla.** El panel mide 400 puntos de ancho y crece con la altura de la pantalla hasta 720 puntos.
- **Respeta tus ajustes.** Apariencia Claro, Oscuro o automática; texto Pequeño, Predeterminado o Grande; con **Reducir movimiento** activado en Ajustes del Sistema, los deslizamientos pasan a ser fundidos rápidos.
- **Idiomas.** Inglés, vietnamita, japonés, chino simplificado, coreano y español.

<p align="center">
<img src="Docs/images/overview.png" alt="Resumen con apariencia Oscuro" width="240">&nbsp;
<img src="Docs/images/overview-light.png" alt="Resumen con apariencia Claro" width="240">
</p>

## Atajos de teclado

Abajo tienes los atajos predeterminados. Cambia, añade o desactiva cualquiera de ellos en **Ajustes → Atajos**; LeanMac avisa de las combinaciones que chocan con macOS o entre sí. Los atajos de ventanas necesitan el permiso de Accesibilidad.

| Acción | Predeterminado |
| --- | --- |
| Mitad izquierda / derecha / superior / inferior | ⌃⌥← / ⌃⌥→ / ⌃⌥↑ / ⌃⌥↓ |
| Arriba a la izquierda / arriba a la derecha / abajo a la izquierda / abajo a la derecha | ⌃⌥U / ⌃⌥I / ⌃⌥J / ⌃⌥K (o teclado numérico 7 / 9 / 1 / 3) |
| Maximizar · centrar · restaurar | ⌃⌥↩ · ⌃⌥C · ⌃⌥⌫ |
| Pantalla siguiente / anterior | ⌥⌘→ o ⌥⌘↑ / ⌥⌘← o ⌥⌘↓ |
| Cambiar de ventana | ⌘Tab o ⌥Tab (añade ⇧ para retroceder) |
| Captura con anotaciones | ⌘⇧4 o F4 |
| Brillo de la pantalla bajo el puntero | ⌘F1 / ⌘F2 |

Si ⌘⇧4 sigue abriendo la herramienta de capturas de macOS, desactiva **Guardar imagen del área seleccionada como archivo** en **Ajustes del Sistema → Teclado → Atajos de teclado → Capturas de pantalla**.

## Instalación

**Requisitos:** un Mac con Apple Silicon y macOS 14 Sonoma o posterior. Algunos controles de hardware y de carga dependen del modelo y de la versión de macOS.

1. Descarga el DMG desde [GitHub Releases](https://github.com/johnnychungg/LeanMac/releases/latest).
2. Ábrelo y arrastra **LeanMac.app** a **Aplicaciones**.
3. Abre LeanMac. La app está autofirmada y no está notarizada por Apple. Si macOS bloquea la primera apertura, ve a **Ajustes del Sistema → Privacidad y seguridad** y elige **Abrir igualmente**.
4. Abre **Ajustes → Permisos** y concede acceso para las funciones que uses.

| Permiso | Se usa para |
| --- | --- |
| Accesibilidad | Ajuste de ventanas, el selector de ventanas, Cortar y pegar en el Finder y los atajos globales |
| Grabación de pantalla | Miniaturas de ventanas y capturas con anotaciones |
| Bluetooth | Sleep Guard |
| Aprobación de administrador | Instalar o eliminar el asistente SMC opcional |

### El asistente SMC opcional

El asistente es un pequeño script que se instala con tu aprobación de administrador. Una entrada de sudoers específica de tu usuario permite a LeanMac ejecutar solo sus comandos fijos. Activa el control del adaptador, la carga gestionada por LeanMac, mantener un nivel más bajo, descargar estando enchufado y el modo activo con la tapa cerrada. El límite de carga de macOS funciona sin él. Cuando una nueva versión de LeanMac incluye un asistente más reciente, **Hardware → Batería** muestra **Hay que actualizar el asistente SMC**; al reinstalarlo se pide la aprobación una vez. Elimínalo cuando quieras en **Ajustes → Avanzado**.

### Ajustes

**General** contiene el idioma, la apariencia, el tamaño del texto y la apertura al iniciar sesión. **Actualizaciones** busca e instala nuevas versiones. **Diagnóstico** copia un informe para notificar errores. **Acerca de LeanMac** muestra la versión y la licencia, y tiene un botón Salir.

## Actualizaciones, privacidad y seguridad

LeanMac accede a la red de dos formas. La comprobación de actualizaciones solo se comunica con GitHub. Los informes de fallos y errores van al servidor de informes propio de LeanMac: los fallos y errores inesperados se envían automáticamente, y **Ajustes → Informar de un problema…** te permite describir un problema y adjuntar capturas de pantalla. Los informes incluyen el registro de LeanMac, las versiones de la app y de macOS y el modelo del Mac; tu nombre, carpeta de inicio, nombre del ordenador, número de serie, correo electrónico y direcciones de red se eliminan antes en tu Mac, y solo el responsable del proyecto puede leer los informes. Desactiva los informes automáticos en **Ajustes → Diagnóstico**. Antes de instalar una actualización, LeanMac verifica los metadatos firmados, la suma de comprobación de la descarga y la identidad de firma de la app. LeanMac comprueba al abrirse y después cada hora, e instala una versión nueva por sí sola mientras su ventana está cerrada, y luego te avisa de que se actualizó. Desactiva la instalación automática en **Ajustes → Actualizaciones**; LeanMac mostrará entonces un botón **Actualizar** junto a su nombre cuando haya una versión nueva. Las copias compiladas por ti se actualizan volviendo a compilar desde el código fuente.

Algunas funciones de hardware dependen de interfaces privadas de macOS y pueden dejar de funcionar tras una actualización del sistema o en otro modelo. Consulta la [política de seguridad](.github/SECURITY.md), el diseño de las actualizaciones ([ADR 0004](Docs/adr/0004-update-check.md), [ADR 0005](Docs/adr/0005-automatic-update-install.md)) y los [avisos de terceros](Docs/third-party.md).

## Compilar desde el código fuente

```bash
git clone https://github.com/johnnychungg/LeanMac.git
cd LeanMac
./Scripts/setup-signing-identity.sh   # once: creates the signing identity
./build.sh                            # builds, installs to /Applications and launches
```

Sigue usando la misma identidad de firma para que macOS conserve tus permisos entre compilaciones.

| Comando | Para qué sirve |
| --- | --- |
| `./build.sh --no-run` | Empaqueta `build/LeanMac.app` sin instalarla |
| `./build.sh --dev --no-run` | Compilación para colaboradores: sin asistente ni escrituras en el SMC |
| `swift test` | Pruebas unitarias (necesita Xcode completo) |
| `LEANMAC_SNAPSHOT_DIR=/path swift test --filter UISnapshotTests` | Genera cada pantalla en PNG en Claro y Oscuro con datos de batería simulados |

Los registros de la app se escriben en `~/Library/Logs/LeanMac/leanmac.log`.

## Contribuir

Empieza por la [guía de contribución](.github/CONTRIBUTING.md) y la [descripción de la arquitectura](Docs/ARCHITECTURE.md). Usa [GitHub Issues](https://github.com/johnnychungg/LeanMac/issues) para errores e ideas y la [política de seguridad](.github/SECURITY.md) para informes privados. Quienes traduzcan pueden seguir la [guía de localización](App/Bundle/Localization/README.md). Los responsables del proyecto encontrarán el [registro de cambios](Docs/CHANGELOG.md) y el [procedimiento de publicación](Docs/releasing.md) en el repositorio.

## Licencia

LeanMac se distribuye bajo [GPL-3.0-only](LICENSE). Es una versión modificada de [HyperMac](https://github.com/mrgoose000000-gif/HyperMac) v1.9.8 (GPL-3.0), con cambios desde el 2026-11-26. La atribución y las licencias del código incluido figuran en los [avisos de terceros](Docs/third-party.md).

# Token Monitor para Google Antigravity

Widget gráfico compacto y nativo para el **panel lateral (Auxiliary Pane)** de **Google Antigravity** que muestra en tiempo real tu consumo total de tokens, eficiencia de caché y desglose por modelo, leyendo únicamente los logs locales de tu máquina.

- **Multiplataforma (Windows, macOS y Linux):**
  - En **Windows** corre sobre PowerShell nativo (**sin Node.js, Python ni Git**).
  - En **macOS y Linux** corre sobre **Python 3** (solo librería estándar, cero dependencias externas).
- **100% privado y offline:** lee directamente tus archivos locales `transcript.jsonl` sin enviar datos a ningún servidor externo.
- **Integrado visualmente con Antigravity:** utiliza tarjetas de doble bisel concéntrico y hereda automáticamente el tema claro/oscuro de la interfaz.

---

## Instalación rápida (1 comando)

### Windows (PowerShell)
```powershell
irm https://raw.githubusercontent.com/jdsgnrinfo/token-monitor-antigravity/main/install.ps1 | iex
```

### macOS y Linux (Terminal)
```bash
curl -fsSL https://raw.githubusercontent.com/jdsgnrinfo/token-monitor-antigravity/main/install.sh | sh
```

---

## Instalación con GitHub CLI (`gh`)

### Windows
```powershell
# Opción A: clonando el repositorio (requiere git)
gh repo clone jdsgnrinfo/token-monitor-antigravity
cd token-monitor-antigravity
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1

# Opción B: solo con gh en 1 línea (sin git)
gh api repos/jdsgnrinfo/token-monitor-antigravity/contents/install.ps1 -H "Accept: application/vnd.github.raw" | iex
```

### macOS y Linux
```bash
# Opción A: clonando el repositorio
gh repo clone jdsgnrinfo/token-monitor-antigravity
cd token-monitor-antigravity
sh ./install.sh

# Opción B: solo con gh en 1 línea (sin git)
gh api repos/jdsgnrinfo/token-monitor-antigravity/contents/install.sh -H "Accept: application/vnd.github.raw" | sh
```

El instalador copia el plugin automáticamente en `~/.gemini/config/plugins/token-monitor/` y configura `mcp_config.json` para tu sistema operativo.

---

## Cómo activarlo en Google Antigravity

Google Antigravity descubre automáticamente los plugins dentro de `~/.gemini/config/plugins/` sin configuración manual:

1. **Verifica que el plugin esté activo (opcional):**
   - Ve a **Skills & Customizations** (o **Plugins**) en la barra lateral izquierda y confirma que **Token Monitor** aparezca habilitado.
   - Si Antigravity ya estaba abierto durante la instalación y el servidor MCP aún no aparece, ve a **Settings → MCP Servers** y reinicia `token-monitor_token_monitor` (o reinicia Antigravity).
2. **Abre el widget en el panel lateral:**
   - En el **panel auxiliar derecho** (donde aparecen Artifacts, Terminals, etc.), haz clic en el botón **`+`** para añadir una pestaña.
   - Selecciona **Token Monitor**.
3. **Listo:** el visor quedará abierto junto a tu chat y se actualizará automáticamente cada **10 segundos** en segundo plano.

---

## Qué hace y cómo funciona Token Monitor

### 1. Lectura de métricas reales locales
Cada vez que interactúas con un agente en Google Antigravity, la aplicación registra cada respuesta del modelo (`PLANNER_RESPONSE`) en:

```text
~/.gemini/antigravity/brain/<conversation-id>/.system_generated/logs/transcript.jsonl
```

El servidor MCP local (`bin/server.ps1` en Windows o `bin/server.py` en macOS/Linux) escanea estos archivos y agrega las métricas exactas de todas tus conversaciones acumuladas (**modo Total**).

### 2. Qué muestra el widget

#### Tarjeta 1 — Consumo · Total
- **Total de tokens:** suma acumulada de todos los tokens procesados (`Input + Caché + Output`), formateada de forma legible (`K`, `M`, `B`) con alineación `tabular-nums`.
- **Turnos y chats:** cantidad total de llamadas al modelo (`turnos`) y conversaciones distintas (`chats`).
- **Porcentaje de caché (`Caché: XX%`):** mide qué proporción del contexto de entrada se reutilizó desde caché en lugar de reenviarse desde cero:
  $$\text{Eficiencia de caché} = \frac{\text{Caché}}{\text{Input} + \text{Caché}} \times 100$$
- **Barra apilada y tarjetas individuales:**
  - **Input (azul):** tokens nuevos enviados al modelo en cada paso (mensajes, archivos leídos, salidas de terminal).
  - **Caché (violeta):** contexto previo reutilizado desde caché (en flujos largos suele representar el 80%–90% del total y consume mucha menos cuota que el input nuevo).
  - **Output (verde):** tokens generados por el modelo (razonamiento, llamadas a herramientas y respuestas).

#### Tarjeta 2 — Desglose por modelo
- Lista todos los modelos utilizados ordenados de mayor a menor consumo.
- Cada fila muestra:
  - Nombre legible del modelo (por ejemplo, `Gemini 4 Neon Medium`).
  - Total acumulado del modelo y barra proporcional respecto al modelo más usado.
  - Detalle exacto `In · Caché · Out` y número de turnos ejecutados.

> **Nota sobre créditos de cuenta:** Google Antigravity no expone localmente el saldo oficial de créditos en la nube. Por eso este monitor se enfoca exclusivamente en tus **tokens reales verificables en disco**, evitando estimaciones o alertas falsas de límite.

---

## Arquitectura del plugin

```text
plugin/
├── plugin.json             # Manifiesto del plugin para descubrimiento automático
├── mcp_config.json         # Registro del servidor MCP local (Windows por defecto; install.sh lo adapta a python3)
├── assets/
│   └── logo.svg            # Icono del plugin en Customizations
├── bin/
│   ├── server.ps1          # Servidor MCP JSON-RPC 2.0 para Windows (PowerShell nativo)
│   └── server.py           # Servidor MCP JSON-RPC 2.0 para macOS y Linux (Python 3 stdlib)
└── ui/
    ├── app.html            # Interfaz del widget (MCP App autocontenida)
    └── ext-apps.bundle.mjs # SDK @modelcontextprotocol/ext-apps embebido offline
```

### Herramientas MCP expuestas
- `open_token_monitor`: punto de entrada registrado como `aux_pane` (`Token Monitor`) que sirve el recurso `ui://token-monitor/app.html` con tipo MIME `text/html;profile=mcp-app`.
- `get_token_stats`: herramienta interna visible solo para la app (`visibility: ["app"]`) invocada cada 10 segundos por el widget para refrescar datos sin consumir tokens del modelo.

---

## Desinstalación

### Windows (PowerShell)
```powershell
irm https://raw.githubusercontent.com/jdsgnrinfo/token-monitor-antigravity/main/uninstall.ps1 | iex
```

### macOS y Linux (Terminal)
```bash
curl -fsSL https://raw.githubusercontent.com/jdsgnrinfo/token-monitor-antigravity/main/uninstall.sh | sh
```

O manualmente eliminando la carpeta `~/.gemini/config/plugins/token-monitor`.

---

## Licencia

[MIT](LICENSE)

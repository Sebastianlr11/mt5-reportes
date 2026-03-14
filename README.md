# 📊 MT5 Reporte Historial con Magic Number

Script MQL5 que genera reportes HTML profesionales del historial de operaciones en MetaTrader 5, con filtrado por Magic Number y metricas de rendimiento. Ideal para traders que usan Expert Advisors y necesitan analizar el desempeno de cada estrategia por separado.

---

## ✨ Features

- 📋 **Reporte HTML completo** — Tabla detallada con todas las operaciones cerradas en el rango de fechas
- 🔗 **Emparejamiento apertura/cierre** — Vincula deals de entrada y salida por `DEAL_POSITION_ID`
- 🎯 **Magic Number destacado** — Cada operacion muestra su Magic Number con estilo visual diferenciado
- 📈 **Metricas de rendimiento** — Profit neto, comision, swap, win rate, ganadoras/perdedoras
- 🏦 **Info de cuenta** — Encabezado con numero de cuenta, broker, servidor y moneda
- 🎨 **Diseno responsive** — CSS moderno con filas alternas, hover y colores por tipo
- ⚙️ **Parametros configurables** — Rango de fechas y nombre del archivo de salida
- 🛡️ **Manejo de errores** — Validacion de fechas, archivo y deals fuera de rango

---

## 🛠️ Tecnologia

![MQL5](https://img.shields.io/badge/MQL5-2962FF?style=flat-square&logo=metatrader5&logoColor=white)
![MetaTrader 5](https://img.shields.io/badge/MetaTrader_5-4A76A8?style=flat-square&logo=metatrader5&logoColor=white)

---

## 📦 Instalacion

1. **Copiar** `ReporteHistorialMagic.mq5` a:
   ```
   [Terminal MT5]\MQL5\Scripts\
   ```

2. **Compilar** en MetaEditor (`F7`)

3. **Ejecutar** desde Navegador → Scripts en MetaTrader 5

4. El reporte se genera en:
   ```
   [Terminal MT5]\MQL5\Files\
   ```

---

## 📝 Parametros de Entrada

| Parametro | Tipo | Default | Descripcion |
|---|---|---|---|
| `InpStartDate` | `datetime` | `2024.01.01` | Fecha de inicio del reporte |
| `InpEndDate` | `datetime` | `2024.12.31` | Fecha de fin del reporte |
| `InpFileName` | `string` | `Reporte_Magic.html` | Nombre del archivo de salida |

---

## 📄 Licencia

MIT

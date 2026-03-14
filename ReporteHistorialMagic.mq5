//+------------------------------------------------------------------+
//|                                    ReporteHistorialMagic.mq5     |
//|                                                                    |
//|  Genera un reporte HTML del historial de operaciones cerradas    |
//|  incluyendo la columna de Magic Number por cada transaccion.     |
//|                                                                    |
//|  INSTRUCCIONES DE USO:                                           |
//|    1. Copiar este archivo a: MQL5\Scripts\                       |
//|    2. Compilar en MetaEditor (F7)                                |
//|    3. Ejecutar desde el panel de Scripts en MT5                  |
//|    4. El reporte HTML se guarda en: MQL5\Files\                  |
//|                                                                    |
//|  LOGICA DE DATOS:                                                |
//|    - Se usa HistorySelect() para cargar el historial             |
//|    - Se filtran solo deals BUY/SELL (no balances ni creditos)    |
//|    - Los deals de APERTURA se emparejan con los de CIERRE        |
//|      usando DEAL_POSITION_ID como clave de enlace                |
//|    - Se extrae DEAL_MAGIC de cada deal                           |
//+------------------------------------------------------------------+
#property copyright   "Reports_MT5"
#property version     "1.00"
#property description "Reporte HTML del historial con Magic Number"
#property script_show_inputs

//+------------------------------------------------------------------+
//| PARAMETROS DE ENTRADA                                            |
//+------------------------------------------------------------------+
input datetime InpStartDate = D'2024.01.01 00:00'; // Fecha de inicio del reporte
input datetime InpEndDate   = D'2024.12.31 23:59'; // Fecha de fin del reporte
input string   InpFileName  = "Reporte_Magic.html"; // Nombre del archivo de salida

//+------------------------------------------------------------------+
//| Estructura para almacenar los datos de una operacion cerrada     |
//+------------------------------------------------------------------+
struct STrade
  {
   ulong             posTicket;    // ID de la posicion (ticket visible al usuario)
   ulong             openDeal;     // Ticket del deal de apertura
   datetime          openTime;     // Fecha/hora de apertura
   string            type;         // "Buy" o "Sell"
   double            volume;       // Volumen en lotes
   string            symbol;       // Simbolo del instrumento
   double            openPrice;    // Precio de apertura
   double            sl;           // Stop Loss al momento de apertura
   double            tp;           // Take Profit al momento de apertura
   datetime          closeTime;    // Fecha/hora de cierre
   double            closePrice;   // Precio de cierre
   double            commission;   // Comision total (apertura + cierre si aplica)
   double            swap;         // Swap acumulado de la posicion
   double            profit;       // Ganancia o perdida neta en divisa de cuenta
   long              magic;        // Magic Number (0 = operacion manual)
  };

//+------------------------------------------------------------------+
//| FUNCION PRINCIPAL DEL SCRIPT                                     |
//+------------------------------------------------------------------+
void OnStart()
  {
//--- Validar que el rango de fechas sea coherente
   if(InpStartDate >= InpEndDate)
     {
      Print("ERROR: La fecha de inicio debe ser anterior a la fecha de fin.");
      return;
     }

   string fileName = InpFileName;
   StringTrimLeft(fileName);
   StringTrimRight(fileName);
   if(StringLen(fileName) == 0)
     {
      Print("ERROR: El nombre del archivo no puede estar vacio.");
      return;
     }

//--- Cargar el historial de deals en el rango de fechas indicado
   if(!HistorySelect(InpStartDate, InpEndDate))
     {
      Print("ERROR: No se pudo cargar el historial. Codigo: ", GetLastError());
      return;
     }

   int totalDeals = HistoryDealsTotal();
   Print("--- Inicio de procesamiento ---");
   Print("Deals encontrados en el rango: ", totalDeals);

   if(totalDeals == 0)
     {
      Print("No hay deals en el rango de fechas especificado.");
      return;
     }

//--- Arrays para indexar los deals de APERTURA por DEAL_POSITION_ID
   long   posIds[];       // IDs de posicion de los deals de entrada
   STrade entryTrades[];  // Datos de los deals de entrada
   int    entryCount = 0;

//--- Array final con operaciones completas (apertura + cierre emparejados)
   STrade closedTrades[];
   int    closedCount = 0;

//===================================================================
//  PASADA 1: Recopilar todos los deals de APERTURA (DEAL_ENTRY_IN)
//  Se guardan en un mapa provisional indexado por positionId
//===================================================================
   for(int i = 0; i < totalDeals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;

      //--- Filtrar: solo operaciones de mercado (BUY/SELL)
      //    Esto descarta: balance, credito, correcciones, dividendos, etc.
      ENUM_DEAL_TYPE dealType = (ENUM_DEAL_TYPE)HistoryDealGetInteger(ticket, DEAL_TYPE);
      if(dealType != DEAL_TYPE_BUY && dealType != DEAL_TYPE_SELL)
         continue;

      //--- Filtrar: solo deals que ABREN una posicion
      ENUM_DEAL_ENTRY dealEntry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(dealEntry != DEAL_ENTRY_IN)
         continue;

      //--- Obtener el ID de posicion para poder emparejarlo con el cierre
      long posId = HistoryDealGetInteger(ticket, DEAL_POSITION_ID);

      //--- Guardar datos del deal de apertura
      ArrayResize(posIds, entryCount + 1);
      ArrayResize(entryTrades, entryCount + 1);

      posIds[entryCount]                 = posId;
      entryTrades[entryCount].posTicket  = (ulong)posId;
      entryTrades[entryCount].openDeal   = ticket;
      entryTrades[entryCount].openTime   = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
      entryTrades[entryCount].type       = (dealType == DEAL_TYPE_BUY) ? "Buy" : "Sell";
      entryTrades[entryCount].volume     = HistoryDealGetDouble(ticket, DEAL_VOLUME);
      entryTrades[entryCount].symbol     = HistoryDealGetString(ticket, DEAL_SYMBOL);
      entryTrades[entryCount].openPrice  = HistoryDealGetDouble(ticket, DEAL_PRICE);
      entryTrades[entryCount].sl         = HistoryDealGetDouble(ticket, DEAL_SL);
      entryTrades[entryCount].tp         = HistoryDealGetDouble(ticket, DEAL_TP);
      entryTrades[entryCount].commission = HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      entryTrades[entryCount].magic      = HistoryDealGetInteger(ticket, DEAL_MAGIC);

      //--- Inicializar campos de cierre (se completan en la Pasada 2)
      entryTrades[entryCount].closeTime  = 0;
      entryTrades[entryCount].closePrice = 0;
      entryTrades[entryCount].swap       = 0;
      entryTrades[entryCount].profit     = 0;

      entryCount++;
     }

//===================================================================
//  PASADA 2: Recopilar deals de CIERRE (DEAL_ENTRY_OUT / INOUT)
//  y construir la operacion completa emparejando con la apertura
//===================================================================
   for(int i = 0; i < totalDeals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;

      //--- Solo operaciones de mercado
      ENUM_DEAL_TYPE dealType = (ENUM_DEAL_TYPE)HistoryDealGetInteger(ticket, DEAL_TYPE);
      if(dealType != DEAL_TYPE_BUY && dealType != DEAL_TYPE_SELL)
         continue;

      //--- Solo deals que CIERRAN una posicion (OUT) o que invierten (INOUT)
      //    DEAL_ENTRY_INOUT ocurre cuando se cierra y se abre en sentido contrario
      ENUM_DEAL_ENTRY dealEntry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(dealEntry != DEAL_ENTRY_OUT && dealEntry != DEAL_ENTRY_INOUT)
         continue;

      long posId = HistoryDealGetInteger(ticket, DEAL_POSITION_ID);

      //--- Buscar el deal de apertura correspondiente por positionId
      int matchIdx = -1;
      for(int j = 0; j < entryCount; j++)
        {
         if(posIds[j] == posId)
           {
            matchIdx = j;
            break;
           }
        }

      //--- Expandir el array de trades cerrados
      ArrayResize(closedTrades, closedCount + 1);

      if(matchIdx >= 0)
        {
         //--- Apertura encontrada: copiar todos los datos del deal de entrada
         closedTrades[closedCount] = entryTrades[matchIdx];
        }
      else
        {
         //--- Apertura fuera del rango seleccionado o no encontrada.
         //    Se rellenan los campos disponibles con los datos del cierre.
         closedTrades[closedCount].posTicket  = (ulong)posId;
         closedTrades[closedCount].openDeal   = 0;
         closedTrades[closedCount].openTime   = 0;
         closedTrades[closedCount].type       = (dealType == DEAL_TYPE_BUY) ? "Buy" : "Sell";
         closedTrades[closedCount].volume     = HistoryDealGetDouble(ticket, DEAL_VOLUME);
         closedTrades[closedCount].symbol     = HistoryDealGetString(ticket, DEAL_SYMBOL);
         closedTrades[closedCount].openPrice  = 0;
         closedTrades[closedCount].sl         = 0;
         closedTrades[closedCount].tp         = 0;
         closedTrades[closedCount].commission = 0;
         closedTrades[closedCount].magic      = HistoryDealGetInteger(ticket, DEAL_MAGIC);
        }

      //--- Completar con los datos del CIERRE
      closedTrades[closedCount].closeTime   = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
      closedTrades[closedCount].closePrice  = HistoryDealGetDouble(ticket, DEAL_PRICE);
      closedTrades[closedCount].swap        = HistoryDealGetDouble(ticket, DEAL_SWAP);
      closedTrades[closedCount].profit      = HistoryDealGetDouble(ticket, DEAL_PROFIT);

      //--- Sumar la comision del deal de cierre (algunos brokers la cobran en ambos lados)
      closedTrades[closedCount].commission += HistoryDealGetDouble(ticket, DEAL_COMMISSION);

      closedCount++;
     }

//--- Verificar que se encontraron operaciones
   if(closedCount == 0)
     {
      Print("No se encontraron operaciones cerradas en el rango especificado.");
      Print("Verifica que las fechas cubran el historial cargado en MT5.");
      return;
     }

   Print("Operaciones cerradas procesadas: ", closedCount);

//--- Generar el archivo HTML con el reporte completo
   WriteHTMLReport(closedTrades, closedCount);
  }

//+------------------------------------------------------------------+
//| Retorna un precio formateado o un guion si el valor es cero      |
//+------------------------------------------------------------------+
string PriceToStr(double value, int digits)
  {
   if(value == 0.0)
      return "&mdash;";
   return DoubleToString(value, digits);
  }

//+------------------------------------------------------------------+
//| Retorna una fecha/hora formateada o un guion si es cero          |
//+------------------------------------------------------------------+
string DateToStr(datetime dt)
  {
   if(dt == 0)
      return "&mdash;";
   return TimeToString(dt, TIME_DATE | TIME_SECONDS);
  }

//+------------------------------------------------------------------+
//| Retorna la clase CSS de profit segun el valor sea +/- o cero     |
//+------------------------------------------------------------------+
string ProfitCSS(double value)
  {
   if(value > 0.0)  return "profit-pos";
   if(value < 0.0)  return "profit-neg";
   return "profit-zero";
  }

//+------------------------------------------------------------------+
//| Genera y escribe el reporte HTML completo en MQL5\Files\         |
//+------------------------------------------------------------------+
void WriteHTMLReport(STrade &trades[], int count)
  {
//--- Calcular totales y estadisticas del conjunto de operaciones
   double totalProfit = 0.0;
   double totalComm   = 0.0;
   double totalSwap   = 0.0;
   int    countWin    = 0;
   int    countLoss   = 0;
   int    countBE     = 0;   // Break-even (profit exactamente cero)

   for(int i = 0; i < count; i++)
     {
      totalProfit += trades[i].profit;
      totalComm   += trades[i].commission;
      totalSwap   += trades[i].swap;
      if(trades[i].profit > 0.0)       countWin++;
      else if(trades[i].profit < 0.0)  countLoss++;
      else                             countBE++;
     }

   double winRate = (count > 0) ? ((double)countWin / count) * 100.0 : 0.0;
   string currency = AccountInfoString(ACCOUNT_CURRENCY);

//--- Abrir el archivo para escritura (crea o sobreescribe si existe)
   int handle = FileOpen(InpFileName, FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(handle == INVALID_HANDLE)
     {
      Print("ERROR: No se pudo crear el archivo '", InpFileName, "'.");
      Print("Codigo de error: ", GetLastError());
      Print("Verifica permisos de escritura en MQL5\\Files\\");
      return;
     }

//=======================================================================
//  HTML: DOCTYPE, HEAD y ESTILOS CSS
//=======================================================================
   FileWriteString(handle, "<!DOCTYPE html>\n");
   FileWriteString(handle, "<html lang=\"es\">\n");
   FileWriteString(handle, "<head>\n");
   FileWriteString(handle, "  <meta charset=\"windows-1252\">\n");
   FileWriteString(handle, "  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\n");
   FileWriteString(handle, "  <title>Reporte Historial - " + AccountInfoString(ACCOUNT_NAME) + "</title>\n");
   FileWriteString(handle, "  <style>\n");
   // Reset y base
   FileWriteString(handle, "    * { box-sizing: border-box; margin: 0; padding: 0; }\n");
   FileWriteString(handle, "    body {\n");
   FileWriteString(handle, "      font-family: 'Segoe UI', Arial, sans-serif;\n");
   FileWriteString(handle, "      font-size: 12px;\n");
   FileWriteString(handle, "      background: #ecf0f1;\n");
   FileWriteString(handle, "      color: #2c3e50;\n");
   FileWriteString(handle, "      padding: 20px;\n");
   FileWriteString(handle, "    }\n");
   // Contenedor principal
   FileWriteString(handle, "    .container {\n");
   FileWriteString(handle, "      max-width: 1500px;\n");
   FileWriteString(handle, "      margin: 0 auto;\n");
   FileWriteString(handle, "      background: #fff;\n");
   FileWriteString(handle, "      padding: 25px;\n");
   FileWriteString(handle, "      border-radius: 6px;\n");
   FileWriteString(handle, "      box-shadow: 0 2px 12px rgba(0,0,0,0.12);\n");
   FileWriteString(handle, "    }\n");
   // Titulos
   FileWriteString(handle, "    h1 { color: #1a3a5c; font-size: 20px; margin-bottom: 4px; }\n");
   FileWriteString(handle, "    h1 .sub { font-size: 13px; color: #7f8c8d; font-weight: normal; margin-left: 8px; }\n");
   // Barra de informacion de cuenta
   FileWriteString(handle, "    .info-bar {\n");
   FileWriteString(handle, "      display: flex; flex-wrap: wrap; gap: 12px;\n");
   FileWriteString(handle, "      background: #eaf4fb;\n");
   FileWriteString(handle, "      border-left: 4px solid #2980b9;\n");
   FileWriteString(handle, "      border-radius: 0 4px 4px 0;\n");
   FileWriteString(handle, "      padding: 10px 15px;\n");
   FileWriteString(handle, "      margin: 14px 0 18px 0;\n");
   FileWriteString(handle, "      font-size: 11.5px;\n");
   FileWriteString(handle, "    }\n");
   FileWriteString(handle, "    .info-bar .item { display: flex; flex-direction: column; }\n");
   FileWriteString(handle, "    .info-bar .lbl { color: #7f8c8d; font-size: 10px; text-transform: uppercase; letter-spacing: 0.5px; }\n");
   FileWriteString(handle, "    .info-bar .val { color: #1a3a5c; font-weight: 600; }\n");
   // Tabla principal
   FileWriteString(handle, "    .tbl-wrap { overflow-x: auto; }\n");
   FileWriteString(handle, "    table {\n");
   FileWriteString(handle, "      border-collapse: collapse;\n");
   FileWriteString(handle, "      width: 100%;\n");
   FileWriteString(handle, "      font-size: 11.5px;\n");
   FileWriteString(handle, "      min-width: 1100px;\n");
   FileWriteString(handle, "    }\n");
   // Encabezados de tabla
   FileWriteString(handle, "    thead th {\n");
   FileWriteString(handle, "      background: #1a3a5c;\n");
   FileWriteString(handle, "      color: #fff;\n");
   FileWriteString(handle, "      padding: 9px 8px;\n");
   FileWriteString(handle, "      text-align: center;\n");
   FileWriteString(handle, "      font-weight: 600;\n");
   FileWriteString(handle, "      white-space: nowrap;\n");
   FileWriteString(handle, "      border: 1px solid #123050;\n");
   FileWriteString(handle, "      letter-spacing: 0.3px;\n");
   FileWriteString(handle, "    }\n");
   // Celdas del cuerpo
   FileWriteString(handle, "    tbody td {\n");
   FileWriteString(handle, "      padding: 5px 8px;\n");
   FileWriteString(handle, "      border: 1px solid #dde4ea;\n");
   FileWriteString(handle, "      white-space: nowrap;\n");
   FileWriteString(handle, "    }\n");
   // Filas alternas
   FileWriteString(handle, "    tbody tr:nth-child(odd)  { background-color: #ffffff; }\n");
   FileWriteString(handle, "    tbody tr:nth-child(even) { background-color: #f4f9fd; }\n");
   FileWriteString(handle, "    tbody tr:hover { background-color: #d6eaf8 !important; cursor: default; }\n");
   // Alineacion de celdas
   FileWriteString(handle, "    .ta-c { text-align: center; }\n");
   FileWriteString(handle, "    .ta-r { text-align: right; }\n");
   FileWriteString(handle, "    .ta-l { text-align: left; }\n");
   // Estilos de tipo de operacion
   FileWriteString(handle, "    .buy  { color: #1a5276; font-weight: bold; }\n");
   FileWriteString(handle, "    .sell { color: #922b21; font-weight: bold; }\n");
   // Estilos de profit
   FileWriteString(handle, "    .profit-pos  { color: #1e8449; font-weight: bold; }\n");
   FileWriteString(handle, "    .profit-neg  { color: #c0392b; font-weight: bold; }\n");
   FileWriteString(handle, "    .profit-zero { color: #7f8c8d; }\n");
   // Magic Number destacado
   FileWriteString(handle, "    .magic-num {\n");
   FileWriteString(handle, "      color: #6c3483;\n");
   FileWriteString(handle, "      font-weight: bold;\n");
   FileWriteString(handle, "      font-family: 'Courier New', monospace;\n");
   FileWriteString(handle, "      background: #f5eef8;\n");
   FileWriteString(handle, "      padding: 1px 5px;\n");
   FileWriteString(handle, "      border-radius: 3px;\n");
   FileWriteString(handle, "      border: 1px solid #d7bde2;\n");
   FileWriteString(handle, "    }\n");
   FileWriteString(handle, "    .magic-zero { color: #aaa; font-family: 'Courier New', monospace; font-size: 10px; }\n");
   // Fila de totales
   FileWriteString(handle, "    .totals-row td {\n");
   FileWriteString(handle, "      background: #d5e8d4 !important;\n");
   FileWriteString(handle, "      font-weight: bold;\n");
   FileWriteString(handle, "      border-top: 2px solid #6aaa64;\n");
   FileWriteString(handle, "    }\n");
   // Caja de resumen estadistico
   FileWriteString(handle, "    .summary-grid {\n");
   FileWriteString(handle, "      display: grid;\n");
   FileWriteString(handle, "      grid-template-columns: repeat(auto-fit, minmax(140px, 1fr));\n");
   FileWriteString(handle, "      gap: 12px;\n");
   FileWriteString(handle, "      margin-top: 18px;\n");
   FileWriteString(handle, "    }\n");
   FileWriteString(handle, "    .summary-card {\n");
   FileWriteString(handle, "      background: #f8f9fa;\n");
   FileWriteString(handle, "      border: 1px solid #dee2e6;\n");
   FileWriteString(handle, "      border-radius: 5px;\n");
   FileWriteString(handle, "      padding: 12px 10px;\n");
   FileWriteString(handle, "      text-align: center;\n");
   FileWriteString(handle, "    }\n");
   FileWriteString(handle, "    .summary-card .s-label {\n");
   FileWriteString(handle, "      font-size: 10px;\n");
   FileWriteString(handle, "      color: #7f8c8d;\n");
   FileWriteString(handle, "      text-transform: uppercase;\n");
   FileWriteString(handle, "      letter-spacing: 0.5px;\n");
   FileWriteString(handle, "      margin-bottom: 4px;\n");
   FileWriteString(handle, "    }\n");
   FileWriteString(handle, "    .summary-card .s-value {\n");
   FileWriteString(handle, "      font-size: 17px;\n");
   FileWriteString(handle, "      font-weight: 700;\n");
   FileWriteString(handle, "      color: #1a3a5c;\n");
   FileWriteString(handle, "    }\n");
   // Footer
   FileWriteString(handle, "    footer {\n");
   FileWriteString(handle, "      margin-top: 22px;\n");
   FileWriteString(handle, "      padding-top: 10px;\n");
   FileWriteString(handle, "      border-top: 1px solid #eee;\n");
   FileWriteString(handle, "      font-size: 10px;\n");
   FileWriteString(handle, "      color: #bbb;\n");
   FileWriteString(handle, "      text-align: right;\n");
   FileWriteString(handle, "    }\n");
   FileWriteString(handle, "  </style>\n");
   FileWriteString(handle, "</head>\n");
   FileWriteString(handle, "<body>\n");
   FileWriteString(handle, "<div class=\"container\">\n");

//=======================================================================
//  HTML: ENCABEZADO Y BARRA DE INFORMACION DE CUENTA
//=======================================================================
   FileWriteString(handle, "<h1>Reporte de Historial de Operaciones");
   FileWriteString(handle, "<span class=\"sub\">con Magic Number &mdash; MetaTrader 5</span></h1>\n");

   FileWriteString(handle, "<div class=\"info-bar\">\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Cuenta</span><span class=\"val\">" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "</span></div>\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Nombre</span><span class=\"val\">" + AccountInfoString(ACCOUNT_NAME) + "</span></div>\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Broker</span><span class=\"val\">" + AccountInfoString(ACCOUNT_COMPANY) + "</span></div>\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Servidor</span><span class=\"val\">" + AccountInfoString(ACCOUNT_SERVER) + "</span></div>\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Desde</span><span class=\"val\">" + TimeToString(InpStartDate, TIME_DATE) + "</span></div>\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Hasta</span><span class=\"val\">" + TimeToString(InpEndDate, TIME_DATE) + "</span></div>\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Moneda</span><span class=\"val\">" + currency + "</span></div>\n");
   FileWriteString(handle, "  <div class=\"item\"><span class=\"lbl\">Operaciones</span><span class=\"val\">" + IntegerToString(count) + "</span></div>\n");
   FileWriteString(handle, "</div>\n");

//=======================================================================
//  HTML: TABLA PRINCIPAL DE OPERACIONES
//=======================================================================
   FileWriteString(handle, "<div class=\"tbl-wrap\">\n");
   FileWriteString(handle, "<table>\n");

   // --- Cabecera de la tabla ---
   FileWriteString(handle, "<thead>\n<tr>\n");
   FileWriteString(handle, "  <th>#</th>\n");
   FileWriteString(handle, "  <th>Ticket</th>\n");
   FileWriteString(handle, "  <th>Apertura</th>\n");
   FileWriteString(handle, "  <th>Tipo</th>\n");
   FileWriteString(handle, "  <th>Volumen</th>\n");
   FileWriteString(handle, "  <th>S&iacute;mbolo</th>\n");
   FileWriteString(handle, "  <th>Precio Apertura</th>\n");
   FileWriteString(handle, "  <th>S / L</th>\n");
   FileWriteString(handle, "  <th>T / P</th>\n");
   FileWriteString(handle, "  <th>Cierre</th>\n");
   FileWriteString(handle, "  <th>Precio Cierre</th>\n");
   FileWriteString(handle, "  <th>Comisi&oacute;n</th>\n");
   FileWriteString(handle, "  <th>Swap</th>\n");
   FileWriteString(handle, "  <th>Profit (" + currency + ")</th>\n");
   FileWriteString(handle, "  <th>&#9733; Magic Number</th>\n");
   FileWriteString(handle, "</tr>\n</thead>\n");

   // --- Cuerpo de la tabla: una fila por operacion cerrada ---
   FileWriteString(handle, "<tbody>\n");

   for(int i = 0; i < count; i++)
     {
      //--- Obtener precision decimal del simbolo (digits)
      //    Si el simbolo no esta en MarketWatch, SymbolInfoInteger devuelve 0
      int digits = (int)SymbolInfoInteger(trades[i].symbol, SYMBOL_DIGITS);
      if(digits <= 0)
         digits = 5; // Precision por defecto para Forex

      //--- Clase CSS para tipo de operacion
      string typeCSS = (trades[i].type == "Buy") ? "buy" : "sell";

      //--- Clase y texto del Magic Number
      string magicText, magicCSS;
      if(trades[i].magic == 0)
        {
         magicText = "Manual";
         magicCSS  = "magic-zero";
        }
      else
        {
         magicText = IntegerToString(trades[i].magic);
         magicCSS  = "magic-num";
        }

      FileWriteString(handle, "<tr>\n");

      // Numero de fila
      FileWriteString(handle, "  <td class=\"ta-c\">" + IntegerToString(i + 1) + "</td>\n");

      // Ticket de posicion
      FileWriteString(handle, "  <td class=\"ta-c\">" + IntegerToString((long)trades[i].posTicket) + "</td>\n");

      // Fecha y hora de apertura
      FileWriteString(handle, "  <td class=\"ta-c\">" + DateToStr(trades[i].openTime) + "</td>\n");

      // Tipo: Buy / Sell con color
      FileWriteString(handle, "  <td class=\"ta-c " + typeCSS + "\">" + trades[i].type + "</td>\n");

      // Volumen en lotes (2 decimales)
      FileWriteString(handle, "  <td class=\"ta-r\">" + DoubleToString(trades[i].volume, 2) + "</td>\n");

      // Simbolo del instrumento
      FileWriteString(handle, "  <td class=\"ta-l\">" + trades[i].symbol + "</td>\n");

      // Precio de apertura (con precision del simbolo)
      FileWriteString(handle, "  <td class=\"ta-r\">" + PriceToStr(trades[i].openPrice, digits) + "</td>\n");

      // Stop Loss
      FileWriteString(handle, "  <td class=\"ta-r\">" + PriceToStr(trades[i].sl, digits) + "</td>\n");

      // Take Profit
      FileWriteString(handle, "  <td class=\"ta-r\">" + PriceToStr(trades[i].tp, digits) + "</td>\n");

      // Fecha y hora de cierre
      FileWriteString(handle, "  <td class=\"ta-c\">" + DateToStr(trades[i].closeTime) + "</td>\n");

      // Precio de cierre (con precision del simbolo)
      FileWriteString(handle, "  <td class=\"ta-r\">" + PriceToStr(trades[i].closePrice, digits) + "</td>\n");

      // Comision (2 decimales, puede ser negativa)
      FileWriteString(handle, "  <td class=\"ta-r\">" + DoubleToString(trades[i].commission, 2) + "</td>\n");

      // Swap (2 decimales)
      FileWriteString(handle, "  <td class=\"ta-r\">" + DoubleToString(trades[i].swap, 2) + "</td>\n");

      // Profit con clase CSS segun sea positivo o negativo
      FileWriteString(handle, "  <td class=\"ta-r " + ProfitCSS(trades[i].profit) + "\">" + DoubleToString(trades[i].profit, 2) + "</td>\n");

      // Magic Number destacado en morado (o "Manual" si es 0)
      FileWriteString(handle, "  <td class=\"ta-c\"><span class=\"" + magicCSS + "\">" + magicText + "</span></td>\n");

      FileWriteString(handle, "</tr>\n");
     }

   // --- Fila de TOTALES al pie de la tabla ---
   FileWriteString(handle, "<tr class=\"totals-row\">\n");
   FileWriteString(handle, "  <td class=\"ta-c\" colspan=\"11\"><b>TOTALES</b></td>\n");
   FileWriteString(handle, "  <td class=\"ta-r\"><b>" + DoubleToString(totalComm,   2) + "</b></td>\n");
   FileWriteString(handle, "  <td class=\"ta-r\"><b>" + DoubleToString(totalSwap,   2) + "</b></td>\n");
   FileWriteString(handle, "  <td class=\"ta-r " + ProfitCSS(totalProfit) + "\"><b>" + DoubleToString(totalProfit, 2) + "</b></td>\n");
   FileWriteString(handle, "  <td class=\"ta-c\">&mdash;</td>\n");
   FileWriteString(handle, "</tr>\n");

   FileWriteString(handle, "</tbody>\n</table>\n");
   FileWriteString(handle, "</div>\n"); // cierre .tbl-wrap

//=======================================================================
//  HTML: TARJETAS DE RESUMEN ESTADISTICO
//=======================================================================
   FileWriteString(handle, "<div class=\"summary-grid\">\n");

   // Profit neto
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Profit Neto</div>\n");
   FileWriteString(handle, "    <div class=\"s-value " + ProfitCSS(totalProfit) + "\">" + DoubleToString(totalProfit, 2) + " " + currency + "</div>\n");
   FileWriteString(handle, "  </div>\n");

   // Comision total
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Comisi&oacute;n Total</div>\n");
   FileWriteString(handle, "    <div class=\"s-value\">" + DoubleToString(totalComm, 2) + " " + currency + "</div>\n");
   FileWriteString(handle, "  </div>\n");

   // Swap total
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Swap Total</div>\n");
   FileWriteString(handle, "    <div class=\"s-value\">" + DoubleToString(totalSwap, 2) + " " + currency + "</div>\n");
   FileWriteString(handle, "  </div>\n");

   // Total de operaciones
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Total Ops.</div>\n");
   FileWriteString(handle, "    <div class=\"s-value\">" + IntegerToString(count) + "</div>\n");
   FileWriteString(handle, "  </div>\n");

   // Operaciones ganadoras
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Ganadoras</div>\n");
   FileWriteString(handle, "    <div class=\"s-value profit-pos\">" + IntegerToString(countWin) + "</div>\n");
   FileWriteString(handle, "  </div>\n");

   // Operaciones perdedoras
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Perdedoras</div>\n");
   FileWriteString(handle, "    <div class=\"s-value profit-neg\">" + IntegerToString(countLoss) + "</div>\n");
   FileWriteString(handle, "  </div>\n");

   // Break-even
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Break-Even</div>\n");
   FileWriteString(handle, "    <div class=\"s-value profit-zero\">" + IntegerToString(countBE) + "</div>\n");
   FileWriteString(handle, "  </div>\n");

   // Win Rate
   FileWriteString(handle, "  <div class=\"summary-card\">\n");
   FileWriteString(handle, "    <div class=\"s-label\">Win Rate</div>\n");
   FileWriteString(handle, "    <div class=\"s-value\">" + DoubleToString(winRate, 1) + "%</div>\n");
   FileWriteString(handle, "  </div>\n");

   FileWriteString(handle, "</div>\n"); // cierre .summary-grid

//=======================================================================
//  HTML: FOOTER Y CIERRE DEL DOCUMENTO
//=======================================================================
   FileWriteString(handle, "<footer>");
   FileWriteString(handle, "Generado el " + TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS));
   FileWriteString(handle, " &nbsp;|&nbsp; MetaTrader 5 &nbsp;|&nbsp; ReporteHistorialMagic.mq5");
   FileWriteString(handle, "</footer>\n");
   FileWriteString(handle, "</div>\n"); // cierre .container
   FileWriteString(handle, "</body>\n</html>\n");

//--- Cerrar el archivo correctamente para volcar el buffer al disco
   FileClose(handle);

//=======================================================================
//  CONFIRMACION EN LA PESTANA DE EXPERTOS (Experts tab)
//=======================================================================
   string filePath = TerminalInfoString(TERMINAL_DATA_PATH) + "\\MQL5\\Files\\" + InpFileName;
   double netResult = totalProfit + totalComm + totalSwap;

   Print("====================================================");
   Print(" REPORTE GENERADO EXITOSAMENTE");
   Print("====================================================");
   Print(" Operaciones exportadas  : ", count);
   Print(" Ganadoras / Perdedoras  : ", countWin, " / ", countLoss);
   Print(" Win Rate                : ", DoubleToString(winRate, 1), "%");
   Print(" Profit total            : ", DoubleToString(totalProfit, 2), " ", currency);
   Print(" Comision total          : ", DoubleToString(totalComm,   2), " ", currency);
   Print(" Swap total              : ", DoubleToString(totalSwap,   2), " ", currency);
   Print(" Resultado neto          : ", DoubleToString(netResult,   2), " ", currency);
   Print("----------------------------------------------------");
   Print(" Archivo guardado en:");
   Print("  ", filePath);
   Print("====================================================");
  }
//+------------------------------------------------------------------+

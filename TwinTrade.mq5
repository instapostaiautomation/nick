//+------------------------------------------------------------------+
//|                                                    TwinTrade.mq5 |
//| One click on the MASTER terminal opens a trade there and the     |
//| opposite trade on the SLAVE terminal (a second MT5 terminal on   |
//| the same PC, logged into the other account).                     |
//|                                                                  |
//| The two terminals talk through small text files in the shared    |
//| MetaTrader "Common\Files" folder, so no passwords are stored.    |
//+------------------------------------------------------------------+
#property version     "1.00"
#property description "One click: this account trades one side, the other terminal trades the opposite side."

#include <Trade\Trade.mqh>

enum ENUM_TWIN_ROLE
  {
   ROLE_MASTER = 0,   // MASTER (has the buttons)
   ROLE_SLAVE  = 1    // SLAVE (copies the opposite side)
  };

input ENUM_TWIN_ROLE InpRole           = ROLE_MASTER; // Role of this terminal
input string         InpChannel        = "A1";        // Channel (must be the same on both terminals)
input double         InpLots           = 0.01;        // Default lot size
input double         InpLotMultiplier  = 1.0;         // SLAVE: lot multiplier
input int            InpSlippagePoints = 30;          // Max slippage for market orders (points)
input long           InpMagic          = 550002;      // Magic number
input int            InpPollMs         = 20;          // SLAVE: how often to check for commands (ms)

#define PREFIX     "TwinTrade_"
#define PANEL      (PREFIX + "panel")
#define LBL_TITLE  (PREFIX + "title")
#define LBL_LOTS   (PREFIX + "lbl_lots")
#define LBL_PRICE  (PREFIX + "lbl_price")
#define EDIT_LOTS  (PREFIX + "edit_lots")
#define EDIT_PRICE (PREFIX + "edit_price")
#define BTN_BUY    (PREFIX + "btn_buy")
#define BTN_SELL   (PREFIX + "btn_sell")
#define BTN_CLOSE  (PREFIX + "btn_close")
#define LBL_LINK   (PREFIX + "lbl_link")
#define LBL_OWN    (PREFIX + "lbl_own")
#define LBL_OTHER  (PREFIX + "lbl_other")

// A command older than this is ignored by the SLAVE.
#define MAX_COMMAND_AGE_SEC 10
// The MASTER refuses to trade if the SLAVE has been silent for longer than this.
#define MAX_HEARTBEAT_AGE_SEC 5
#define ACK_TIMEOUT_MS 5000

CTrade trade;

string g_cmdFile;
string g_ackFile;
string g_hbFile;

// MASTER state
int    g_seq      = 0;
string g_sentId   = "";
bool   g_acked    = true;
uint   g_sentTick = 0;
long   g_hbTime   = 0;
long   g_hbLogin  = 0;
string g_hbSymbol = "";

// SLAVE state
string g_lastId     = "";
uint   g_lastHbTick = 0;

//+------------------------------------------------------------------+
//| Shared-file helpers                                              |
//+------------------------------------------------------------------+
bool WriteLine(const string name, const string text)
  {
   string tmp = name + ".tmp";
   int h = FileOpen(tmp, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h != INVALID_HANDLE)
     {
      FileWriteString(h, text + "\r\n");
      FileClose(h);
      // Rename so the reader never sees a half-written file.
      for(int i = 0; i < 5; i++)
        {
         if(FileMove(tmp, FILE_COMMON, name, FILE_COMMON | FILE_REWRITE))
            return true;
         Sleep(2);
        }
     }
   h = FileOpen(name, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ);
   if(h == INVALID_HANDLE)
      return false;
   FileWriteString(h, text + "\r\n");
   FileClose(h);
   return true;
  }

bool ReadLine(const string name, string &line)
  {
   line = "";
   if(!FileIsExist(name, FILE_COMMON))
      return false;
   int h = FileOpen(name, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
      return false;
   line = FileReadString(h);
   FileClose(h);
   return StringLen(line) > 0;
  }

//+------------------------------------------------------------------+
//| Panel helpers                                                    |
//+------------------------------------------------------------------+
void MakeLabel(const string name, const int x, const int y, const string text, const color clr)
  {
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }

void SetLabel(const string name, const string text, const color clr)
  {
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
  }

void MakeEdit(const string name, const int x, const int y, const int w, const string text)
  {
   ObjectCreate(0, name, OBJ_EDIT, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, 22);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 10);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrBlack);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, clrWhite);
   ObjectSetInteger(0, name, OBJPROP_ALIGN, ALIGN_CENTER);
   ObjectSetInteger(0, name, OBJPROP_READONLY, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }

void MakeButton(const string name, const int x, const int y, const int w, const string text, const color bg)
  {
   ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, 28);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }

void BuildPanel()
  {
   bool master = (InpRole == ROLE_MASTER);

   ObjectCreate(0, PANEL, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, PANEL, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, PANEL, OBJPROP_XDISTANCE, 10);
   ObjectSetInteger(0, PANEL, OBJPROP_YDISTANCE, 25);
   ObjectSetInteger(0, PANEL, OBJPROP_XSIZE, 380);
   ObjectSetInteger(0, PANEL, OBJPROP_YSIZE, master ? 250 : 100);
   ObjectSetInteger(0, PANEL, OBJPROP_BGCOLOR, C'30,30,30');
   ObjectSetInteger(0, PANEL, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, PANEL, OBJPROP_COLOR, clrDimGray);
   ObjectSetInteger(0, PANEL, OBJPROP_SELECTABLE, false);

   MakeLabel(LBL_TITLE, 20, 32, "TwinTrade " + (master ? "MASTER" : "SLAVE") + "  channel " + InpChannel, clrGold);

   int y = 55;
   if(master)
     {
      MakeLabel(LBL_LOTS, 20, y + 3, "Lots", clrSilver);
      MakeEdit(EDIT_LOTS, 150, y, 100, DoubleToString(InpLots, 2));
      y += 28;
      MakeLabel(LBL_PRICE, 20, y + 3, "Price (0 = market)", clrSilver);
      MakeEdit(EDIT_PRICE, 150, y, 100, "0");
      y += 32;
      MakeButton(BTN_BUY, 20, y, 175, "BUY here / SELL other", clrSeaGreen);
      MakeButton(BTN_SELL, 205, y, 175, "SELL here / BUY other", clrFireBrick);
      y += 34;
      MakeButton(BTN_CLOSE, 20, y, 360, "CLOSE ALL on both accounts", clrDimGray);
      y += 38;
     }
   MakeLabel(LBL_LINK, 20, y, master ? "Other terminal: checking..." : "Listening for MASTER...", clrSilver);
   MakeLabel(LBL_OWN, 20, y + 18, "This: -", clrSilver);
   if(master)
      MakeLabel(LBL_OTHER, 20, y + 36, "Other: -", clrSilver);
   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Trading                                                          |
//+------------------------------------------------------------------+
double NormalizeLots(double lots)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step > 0)
      lots = MathRound(lots / step) * step;
   if(lots < vmin)
      lots = vmin;
   if(lots > vmax)
      lots = vmax;
   return NormalizeDouble(lots, 3);
  }

bool TradingAllowed(string &msg)
  {
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
     {
      msg = "Algo Trading is OFF in this terminal";
      return false;
     }
   return true;
  }

// price <= 0 sends a market order. Otherwise a pending order is placed at
// that price: a limit order if the price is on the better side of the
// market, a stop order if it is on the worse side.
bool Execute(const bool isBuy, double lots, const double price, string &msg)
  {
   if(!TradingAllowed(msg))
      return false;
   lots = NormalizeLots(lots);
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t))
     {
      msg = "no price for " + _Symbol;
      return false;
     }

   bool   sent;
   string what;
   if(price <= 0.0)
     {
      what = isBuy ? "BUY" : "SELL";
      sent = isBuy ? trade.Buy(lots, _Symbol, 0.0, 0.0, 0.0, "TwinTrade")
                   : trade.Sell(lots, _Symbol, 0.0, 0.0, 0.0, "TwinTrade");
     }
   else
     {
      double p = NormalizeDouble(price, _Digits);
      if(isBuy)
        {
         bool limit = (p < t.ask);
         what = limit ? "BUY LIMIT" : "BUY STOP";
         sent = limit ? trade.BuyLimit(lots, p, _Symbol, 0.0, 0.0, ORDER_TIME_GTC, 0, "TwinTrade")
                      : trade.BuyStop(lots, p, _Symbol, 0.0, 0.0, ORDER_TIME_GTC, 0, "TwinTrade");
        }
      else
        {
         bool limit = (p > t.bid);
         what = limit ? "SELL LIMIT" : "SELL STOP";
         sent = limit ? trade.SellLimit(lots, p, _Symbol, 0.0, 0.0, ORDER_TIME_GTC, 0, "TwinTrade")
                      : trade.SellStop(lots, p, _Symbol, 0.0, 0.0, ORDER_TIME_GTC, 0, "TwinTrade");
        }
     }

   uint rc = trade.ResultRetcode();
   bool ok = sent && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL);
   double shown = (price <= 0.0) ? trade.ResultPrice() : NormalizeDouble(price, _Digits);
   if(ok)
      msg = StringFormat("%s %s lots @ %s", what, DoubleToString(lots, 2), DoubleToString(shown, _Digits));
   else
      msg = StringFormat("%s FAILED: %s (%u)", what, trade.ResultRetcodeDescription(), rc);
   return ok;
  }

// Closes this EA's positions and deletes its pending orders on this chart's symbol.
bool CloseAll(string &msg)
  {
   if(!TradingAllowed(msg))
      return false;
   int closed = 0, failed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      if(trade.PositionClose(ticket))
         closed++;
      else
         failed++;
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol || OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;
      if(trade.OrderDelete(ticket))
         closed++;
      else
         failed++;
     }
   msg = StringFormat("CLOSE: %d closed, %d failed", closed, failed);
   return failed == 0;
  }

//+------------------------------------------------------------------+
//| MASTER                                                           |
//+------------------------------------------------------------------+
bool SlaveAlive()
  {
   return g_hbTime > 0 && (long)TimeLocal() - g_hbTime <= MAX_HEARTBEAT_AGE_SEC;
  }

double EditValue(const string name)
  {
   string text = ObjectGetString(0, name, OBJPROP_TEXT);
   StringReplace(text, ",", ".");
   StringTrimLeft(text);
   StringTrimRight(text);
   return StringToDouble(text);
  }

// action is "BUY", "SELL" or "CLOSE", as seen from the MASTER account.
void MasterAction(const string action)
  {
   MasterPoll();
   if(!SlaveAlive())
     {
      SetLabel(LBL_OWN, "This: nothing sent, other terminal is not connected", clrOrangeRed);
      return;
     }
   string msg;
   if(!TradingAllowed(msg))
     {
      SetLabel(LBL_OWN, "This: " + msg, clrOrangeRed);
      return;
     }
   double lots  = EditValue(EDIT_LOTS);
   double price = EditValue(EDIT_PRICE);
   if(action != "CLOSE" && lots <= 0.0)
     {
      SetLabel(LBL_OWN, "This: lot size must be above 0", clrOrangeRed);
      return;
     }

   g_seq++;
   g_sentId = IntegerToString((long)TimeLocal()) + "_" + IntegerToString(GetTickCount()) + "_" + IntegerToString(g_seq);
   string line = g_sentId + ";" + action + ";" + DoubleToString(lots, 2) + ";" +
                 DoubleToString(price, _Digits) + ";" + IntegerToString((long)TimeLocal());
   // The command goes out first so the other terminal starts while this one is still sending.
   if(!WriteLine(g_cmdFile, line))
     {
      g_sentId = "";
      SetLabel(LBL_OWN, "This: nothing sent, could not write the command file", clrOrangeRed);
      return;
     }
   g_acked    = false;
   g_sentTick = GetTickCount();
   SetLabel(LBL_OTHER, "Other: waiting...", clrSilver);

   bool ok = (action == "CLOSE") ? CloseAll(msg) : Execute(action == "BUY", lots, price, msg);
   SetLabel(LBL_OWN, "This: " + msg, ok ? clrLime : clrOrangeRed);
   Print("TwinTrade MASTER: ", msg);
   ChartRedraw(0);
  }

void MasterPoll()
  {
   string line;
   string p[];
   if(ReadLine(g_hbFile, line) && StringSplit(line, ';', p) >= 3)
     {
      long ts = StringToInteger(p[0]);
      if(ts > 0)
        {
         g_hbTime   = ts;
         g_hbLogin  = StringToInteger(p[1]);
         g_hbSymbol = p[2];
        }
     }
   if(!SlaveAlive())
      SetLabel(LBL_LINK, "Other terminal: NOT CONNECTED", clrOrangeRed);
   else
      if(g_hbLogin == AccountInfoInteger(ACCOUNT_LOGIN))
         SetLabel(LBL_LINK, "Other terminal: SAME ACCOUNT as this one!", clrOrangeRed);
      else
         SetLabel(LBL_LINK, "Other terminal: connected, account " + IntegerToString(g_hbLogin) + " " + g_hbSymbol, clrLime);

   if(g_sentId != "" && !g_acked)
     {
      if(ReadLine(g_ackFile, line) && StringSplit(line, ';', p) >= 3 && p[0] == g_sentId)
        {
         g_acked = true;
         SetLabel(LBL_OTHER, "Other: " + p[2], p[1] == "OK" ? clrLime : clrOrangeRed);
        }
      else
         if(GetTickCount() - g_sentTick > ACK_TIMEOUT_MS)
           {
            g_acked = true;
            SetLabel(LBL_OTHER, "Other: NO RESPONSE, check the other terminal", clrOrangeRed);
           }
     }
   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| SLAVE                                                            |
//+------------------------------------------------------------------+
void SlaveHeartbeat()
  {
   g_lastHbTick = GetTickCount();
   WriteLine(g_hbFile, IntegerToString((long)TimeLocal()) + ";" +
             IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + ";" + _Symbol);
  }

void SlavePoll()
  {
   if(GetTickCount() - g_lastHbTick >= 1000)
      SlaveHeartbeat();

   string line;
   string p[];
   if(!ReadLine(g_cmdFile, line) || StringSplit(line, ';', p) < 5)
      return;
   if(p[0] == g_lastId)
      return;
   g_lastId = p[0];

   string id     = p[0];
   string action = p[1];
   double lots   = StringToDouble(p[2]) * InpLotMultiplier;
   double price  = StringToDouble(p[3]);
   long   age    = (long)TimeLocal() - StringToInteger(p[4]);

   string msg;
   bool   ok;
   if(age > MAX_COMMAND_AGE_SEC || age < -MAX_COMMAND_AGE_SEC)
     {
      ok  = false;
      msg = "command ignored, too old";
     }
   else
      if(action == "CLOSE")
         ok = CloseAll(msg);
      else
         if(action == "BUY" || action == "SELL")
            // Opposite side of what the MASTER did.
            ok = Execute(action == "SELL", lots, price, msg);
         else
           {
            ok  = false;
            msg = "unknown command " + action;
           }

   StringReplace(msg, ";", ",");
   WriteLine(g_ackFile, id + ";" + (ok ? "OK" : "FAIL") + ";" + msg);
   SetLabel(LBL_OWN, "This: " + msg, ok ? clrLime : clrOrangeRed);
   Print("TwinTrade SLAVE: ", msg);
   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Event handlers                                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_cmdFile = PREFIX + InpChannel + ".cmd";
   g_ackFile = PREFIX + InpChannel + ".ack";
   g_hbFile  = PREFIX + InpChannel + ".hb";

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints((ulong)InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetAsyncMode(false);

   BuildPanel();

   if(InpRole == ROLE_SLAVE)
     {
      // Remember the command already in the file so an old click is never replayed.
      string line;
      string p[];
      if(ReadLine(g_cmdFile, line) && StringSplit(line, ';', p) >= 1)
         g_lastId = p[0];
      SlaveHeartbeat();
      EventSetMillisecondTimer(MathMax(InpPollMs, 5));
     }
   else
      EventSetMillisecondTimer(100);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(InpRole == ROLE_SLAVE)
      FileDelete(g_hbFile, FILE_COMMON);
   ObjectsDeleteAll(0, PREFIX);
   ChartRedraw(0);
  }

void OnTick()
  {
  }

void OnTimer()
  {
   if(InpRole == ROLE_SLAVE)
      SlavePoll();
   else
      MasterPoll();
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id != CHARTEVENT_OBJECT_CLICK || InpRole != ROLE_MASTER)
      return;
   if(sparam == BTN_BUY)
      MasterAction("BUY");
   else
      if(sparam == BTN_SELL)
         MasterAction("SELL");
      else
         if(sparam == BTN_CLOSE)
            MasterAction("CLOSE");
         else
            return;
   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   ChartRedraw(0);
  }
//+------------------------------------------------------------------+

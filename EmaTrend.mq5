//+------------------------------------------------------------------+
//|                                                     EmaTrend.mq5 |
//| EMA strategy for one account. A trade is opened only when three  |
//| conditions agree on the last closed candle:                      |
//|   1. Trend:    price is above (buy) / below (sell) the trend EMA |
//|   2. Signal:   fast EMA crossed the slow EMA in that direction   |
//|   3. Momentum: RSI is on the same side of its middle level       |
//| Every trade gets a stop loss and take profit based on ATR.       |
//+------------------------------------------------------------------+
#property version     "1.00"
#property description "EMA cross + trend EMA + RSI filter, with ATR stop loss and take profit."

#include <Trade\Trade.mqh>

input int    InpFastEma              = 9;      // Fast EMA period
input int    InpSlowEma              = 21;     // Slow EMA period
input int    InpTrendEma             = 200;    // Trend EMA period
input int    InpRsiPeriod            = 14;     // RSI period
input double InpRsiLevel             = 50.0;   // RSI level: buy above it, sell below (100 - level)
input int    InpAtrPeriod            = 14;     // ATR period
input double InpSlAtrMult            = 1.5;    // Stop loss = ATR x this
input double InpRewardRisk           = 2.0;    // Take profit = stop loss x this
input double InpRiskPercent          = 1.0;    // Risk per trade, % of balance
input double InpFixedLots            = 0.0;    // Fixed lot size (0 = use risk %)
input int    InpMaxSpreadPoints      = 0;      // Skip the trade if spread is above this (0 = off)
input bool   InpCloseOnOppositeCross = true;   // Close the trade when the EMAs cross back
input long   InpMagic                = 550003; // Magic number

CTrade trade;

int g_fast  = INVALID_HANDLE;
int g_slow  = INVALID_HANDLE;
int g_trend = INVALID_HANDLE;
int g_rsi   = INVALID_HANDLE;
int g_atr   = INVALID_HANDLE;

datetime g_lastBar = 0;

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
// Fills v[0] with the candle before the last closed one and v[1] with the last closed one.
bool LastTwo(const int handle, double &v[])
  {
   return CopyBuffer(handle, 0, 1, 2, v) == 2;
  }

// Returns the ticket of this EA's open position on this symbol, or 0.
ulong OwnPosition(long &type)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      type = PositionGetInteger(POSITION_TYPE);
      return ticket;
     }
   return 0;
  }

double LotsForRisk(const bool isBuy, const double entry, const double slDist)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);

   double lots = InpFixedLots;
   if(lots <= 0.0)
     {
      double lossPerLot = 0.0;
      double sl = isBuy ? entry - slDist : entry + slDist;
      if(!OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, lossPerLot) || lossPerLot >= 0.0)
         return 0.0;
      double riskMoney = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
      lots = riskMoney / MathAbs(lossPerLot);
     }
   if(step > 0)
      lots = MathFloor(lots / step) * step;
   if(lots < vmin)
     {
      // The smallest allowed lot risks more than InpRiskPercent on this balance.
      Print("EmaTrend: risk size is below the minimum lot, using ", DoubleToString(vmin, 2));
      lots = vmin;
     }
   if(lots > vmax)
      lots = vmax;
   return NormalizeDouble(lots, 3);
  }

void OpenTrade(const bool isBuy, const double atr)
  {
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t))
      return;
   if(InpMaxSpreadPoints > 0 && (t.ask - t.bid) / _Point > InpMaxSpreadPoints)
     {
      Print("EmaTrend: signal skipped, spread too wide");
      return;
     }

   double slDist  = atr * InpSlAtrMult;
   double minDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(slDist < minDist)
      slDist = minDist;
   if(slDist <= 0.0)
      return;

   double entry = isBuy ? t.ask : t.bid;
   double sl    = NormalizeDouble(isBuy ? entry - slDist : entry + slDist, _Digits);
   double tp    = NormalizeDouble(isBuy ? entry + slDist * InpRewardRisk : entry - slDist * InpRewardRisk, _Digits);
   double lots  = LotsForRisk(isBuy, entry, slDist);
   if(lots <= 0.0)
      return;

   bool sent = isBuy ? trade.Buy(lots, _Symbol, 0.0, sl, tp, "EmaTrend")
                     : trade.Sell(lots, _Symbol, 0.0, sl, tp, "EmaTrend");
   if(!sent)
      Print("EmaTrend: order failed: ", trade.ResultRetcodeDescription(), " (", trade.ResultRetcode(), ")");
  }

//+------------------------------------------------------------------+
//| Event handlers                                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpFastEma >= InpSlowEma)
     {
      Print("EmaTrend: Fast EMA period must be smaller than Slow EMA period");
      return INIT_PARAMETERS_INCORRECT;
     }
   g_fast  = iMA(_Symbol, _Period, InpFastEma, 0, MODE_EMA, PRICE_CLOSE);
   g_slow  = iMA(_Symbol, _Period, InpSlowEma, 0, MODE_EMA, PRICE_CLOSE);
   g_trend = iMA(_Symbol, _Period, InpTrendEma, 0, MODE_EMA, PRICE_CLOSE);
   g_rsi   = iRSI(_Symbol, _Period, InpRsiPeriod, PRICE_CLOSE);
   g_atr   = iATR(_Symbol, _Period, InpAtrPeriod);
   if(g_fast == INVALID_HANDLE || g_slow == INVALID_HANDLE || g_trend == INVALID_HANDLE ||
      g_rsi == INVALID_HANDLE || g_atr == INVALID_HANDLE)
     {
      Print("EmaTrend: could not create indicators");
      return INIT_FAILED;
     }
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   IndicatorRelease(g_fast);
   IndicatorRelease(g_slow);
   IndicatorRelease(g_trend);
   IndicatorRelease(g_rsi);
   IndicatorRelease(g_atr);
  }

void OnTick()
  {
   // Decisions are made once per candle, on closed candles only.
   datetime bar = iTime(_Symbol, _Period, 0);
   if(bar == 0 || bar == g_lastBar)
      return;

   double fast[], slow[], trend[], rsi[], atr[];
   if(!LastTwo(g_fast, fast) || !LastTwo(g_slow, slow) || !LastTwo(g_trend, trend) ||
      !LastTwo(g_rsi, rsi) || !LastTwo(g_atr, atr))
      return;
   g_lastBar = bar;

   double close1  = iClose(_Symbol, _Period, 1);
   bool   crossUp = fast[0] <= slow[0] && fast[1] > slow[1];
   bool   crossDn = fast[0] >= slow[0] && fast[1] < slow[1];

   long  type   = 0;
   ulong ticket = OwnPosition(type);
   if(ticket != 0)
     {
      if(InpCloseOnOppositeCross &&
         ((type == POSITION_TYPE_BUY && crossDn) || (type == POSITION_TYPE_SELL && crossUp)))
         trade.PositionClose(ticket);
      return;
     }

   bool buy  = crossUp && close1 > trend[1] && rsi[1] > InpRsiLevel;
   bool sell = crossDn && close1 < trend[1] && rsi[1] < 100.0 - InpRsiLevel;
   if(buy)
      OpenTrade(true, atr[1]);
   else
      if(sell)
         OpenTrade(false, atr[1]);
  }
//+------------------------------------------------------------------+

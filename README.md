# TwinTrade (MT5)

Ek click par do MT5 accounts mein ulta trade: jis terminal par button dabaya (MASTER) wahan BUY, doosre terminal (SLAVE) par SELL, ya iska ulta.

`TwinTrade.mq5` ek hi Expert Advisor hai jo dono terminals par chalta hai. Dono terminals MetaTrader ke shared `Common\Files` folder ke zariye baat karte hain, isliye koi password kahin save nahi hota.

## Zaroorat

- Ek hi Windows PC ya VPS par **do MT5 terminals**, har ek alag account mein logged in. Doosra terminal alag folder mein install karo.
- Dono terminals mein wahi symbol (jaise `XAUUSD`) ka chart khula ho.

## Setup

1. Dono terminals mein: `File → Open Data Folder → MQL5 → Experts` mein `TwinTrade.mq5` copy karo.
2. MetaEditor mein file kholo aur `F7` se compile karo (dono terminals mein).
3. Dono terminals mein toolbar ka **Algo Trading** button ON karo.
4. Terminal 1 mein EA ko chart par lagao, `Role = MASTER`.
5. Terminal 2 mein EA ko chart par lagao, `Role = SLAVE`.
6. `Channel` dono mein same rakho (default `A1`).

MASTER panel par `Other terminal: connected, account ...` hara dikhe to link theek hai.

## Use

| Control | Kaam |
| --- | --- |
| Lots | Lot size (SLAVE par `Lot multiplier` se badal sakta hai) |
| Price | `0` = market order. Koi price likho (jaise `4150.02`) to dono accounts mein usi price par pending order lagta hai |
| BUY here / SELL other | Is account mein buy, doosre mein sell |
| SELL here / BUY other | Is account mein sell, doosre mein buy |
| CLOSE ALL on both accounts | Dono accounts mein is EA ki positions band aur pending orders delete |

Har click ke baad panel par dono accounts ka result dikhta hai (`This:` aur `Other:`).

## Price ke baare mein

- **Market order (`Price = 0`)**: dono turant fill hote hain, lekin buy ask par aur sell bid par, to dono ke price mein spread jitna farq rahega. Ye broker ka spread hai, EA ise hata nahi sakta.
- **Pending order (`Price` bhara ho)**: dono orders usi price par lagte hain. Price market ke kis taraf hai, uske hisaab se EA limit ya stop order chunta hai. Dono alag time par fill ho sakte hain, aur ek fill hokar doosra pending reh sakta hai. Stop order mein slippage aa sakta hai.

## Dhyan rakho

- Agar SLAVE connected nahi hai to MASTER kuch nahi bhejta, taaki sirf ek taraf trade na khule.
- Phir bhi ek side fail ho sakti hai (margin kam, market band, requote). Panel par laal message aaye to doosra account turant check karo.
- EA sirf apne magic number wali positions band karta hai, haath se khole gaye trades ko nahi chhedta.
- Pehle **demo accounts** par test karo.
- Do accounts mein opposite positions broker ke rules ke against ho sakti hain. Apne broker ke terms check kar lo.

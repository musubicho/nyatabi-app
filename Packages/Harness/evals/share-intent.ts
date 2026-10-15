import { routeShare, type ShareIntent, type SharePage } from '../src/scenes/share/router.ts';
import { save } from './support.ts';

const JEV = { apiKey: process.env.JEV_API_KEY ?? '', model: process.env.JEV_MODEL ?? 'jev-latest', baseUrl: process.env.JEV_BASE_URL ?? 'https://api.typesafe.ai' };
if (!JEV.apiKey) throw new Error('Set JEV_API_KEY to run the share intent eval');
const out = process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-share-intent/raw.json`;

const trip = { kind: 'trip' as const, name: 'Kyoto 5 days', dates: '2026-10-14 – 2026-10-18' };
const daily = { kind: 'ledger' as const, name: 'Everyday' };
type Case = { id: string; expect: ShareIntent; page: Omit<SharePage, 'note' | 'target'>; note?: string; target?: SharePage['target'] };

const cases: Case[] = [
  { id: 'place-tabelog', expect: 'place', page: { url: 'https://tabelog.com/kyoto/A2601/A260201/26002446/', title: '麺屋 猪一 - 京都河原町/ラーメン | 食べログ', type: 'restaurant',
    text: '麺屋 猪一 京都河原町駅から徒歩3分 営業時間 11:00〜15:00 18:00〜21:00 定休日 不定休 予算 ¥1,000〜¥1,999 口コミ 4.0' } },
  { id: 'place-hotel-listing', expect: 'place', page: { url: 'https://www.booking.com/hotel/jp/the-gate-kyoto.html', title: 'THE GATE HOTEL Kyoto Takasegawa – Updated 2026 Prices', type: 'Hotel',
    text: 'Located in Kyoto, 1.2 km from Nishiki Market. Check availability. Select dates to see prices. Guest reviews 9.1 Superb. Facilities: free WiFi, restaurant, bar.' } },
  { id: 'place-wikipedia', expect: 'place', page: { url: 'https://en.wikipedia.org/wiki/Kinkaku-ji', title: 'Kinkaku-ji - Wikipedia', type: 'article',
    text: 'Kinkaku-ji, officially named Rokuon-ji, is a Zen Buddhist temple in Kyoto, Japan. It is one of the most popular buildings in Kyoto, attracting many visitors annually.' } },
  { id: 'place-airbnb-listing', expect: 'place', page: { url: 'https://www.airbnb.com/rooms/48291022', title: 'Machiya townhouse near Gion · Entire home · 2 bedrooms', type: 'website',
    text: 'Entire home hosted by Keiko. 4 guests · 2 bedrooms · 2 beds · 1 bath. Add dates for prices. Where you’ll be: Higashiyama Ward, Kyoto.' } },
  { id: 'place-museum', expect: 'place', page: { url: 'https://www.kyohaku.go.jp/eng/', title: 'Kyoto National Museum', type: 'website',
    text: 'Opening hours 9:30–17:00 (last entry 16:30). Closed Mondays. Access: 10 min walk from Shichijo Station. Current exhibitions.' } },
  { id: 'place-xhs-cafe', expect: 'place', page: { url: 'https://www.xiaohongshu.com/explore/66f1a2b3', title: '京都鸭川边的宝藏咖啡馆☕️ 一定要去！', type: 'article',
    text: '在鸭川边发现的超安静咖啡馆，二楼窗边能看到河景，抹茶拿铁超好喝。地址：京都市中京区木屋町通三条下ル 营业 9:00-18:00 周三休' } },
  { id: 'place-ramen-ja', expect: 'place', page: { url: 'https://www.ichiran.com/shop/kansai/kyoto-kawaramachi/', title: '一蘭 京都河原町店', type: 'website',
    text: '店舗情報 住所 京都府京都市中京区河原町通四条上ル 営業時間 10:00〜翌6:00 席数 49席 アクセス 阪急京都河原町駅 9番出口すぐ' } },
  { id: 'place-tour-listing', expect: 'place', page: { url: 'https://www.klook.com/activity/1234-arashiyama-sagano-train/', title: 'Sagano Romantic Train Ticket (Arashiyama) – Klook', type: 'product',
    text: 'From ¥880. Select date and package. Enjoy the scenic ride along the Hozugawa Ravine between Saga Torokko and Kameoka Torokko stations.' } },
  { id: 'booking-flight', expect: 'booking', page: { url: 'https://www.ana.co.jp/en/jp/book-plan/reservation/confirm', title: 'Reservation complete | ANA', type: 'FlightReservation',
    text: 'Your reservation is complete. Reservation number 8KQ2TX. NH 920 18 Oct 2026 Tokyo (Haneda) 18:30 → Osaka (Itami) 19:40. Passengers: YAMADA/HANAKO MS. Total ¥18,450 charged to VISA ****4242.' } },
  { id: 'booking-hotel', expect: 'booking', page: { url: 'https://secure.booking.com/confirmation.html', title: 'Your booking is confirmed – Booking.com', type: 'LodgingReservation',
    text: 'Thanks, Hanako! Your booking in Kyoto is confirmed. THE GATE HOTEL Kyoto Takasegawa. Check-in Wed 14 Oct from 15:00. Check-out Sun 18 Oct until 11:00. Confirmation number 4271.553.920. You’ll pay at the property.' } },
  { id: 'booking-airbnb', expect: 'booking', page: { url: 'https://www.airbnb.com/trips/v1/reservation-details/HMXK2YQ8', title: 'Reservation confirmed · Machiya townhouse near Gion', type: 'website',
    text: 'You’re going to Kyoto! Check-in Oct 14, 4:00 PM. Checkout Oct 18, 10:00 AM. Confirmation code HMXK2YQ8. Total paid ¥86,400.' } },
  { id: 'booking-train-ja', expect: 'booking', page: { url: 'https://smart-ex.jp/reservation/complete', title: '予約完了 | スマートEX', type: 'TrainReservation',
    text: 'ご予約が完了しました。のぞみ 21号 10月14日 東京 9:00発 → 京都 11:15着 7号車 12番A席 お預かり番号 1234 合計 14,170円' } },
  { id: 'booking-ctrip-zh', expect: 'booking', page: { url: 'https://m.ctrip.com/webapp/hotel/orderdetail/1189234', title: '订单详情 - 携程旅行', type: 'website',
    text: '预订成功 京都东山町家民宿 入住 10月14日 离店 10月18日 4晚 1间 订单号 1189234 在线支付 ¥4,280 已支付' } },
  { id: 'booking-voucher', expect: 'booking', page: { url: 'https://www.klook.com/order/voucher/KLK8812', title: 'Voucher – Sagano Romantic Train | Klook', type: 'website',
    text: 'Booking confirmed. Booking reference KLK8812. Date: 16 Oct 2026, 10:02 departure. Show this voucher at the station. 2 adults.' } },
  { id: 'booking-restaurant', expect: 'booking', page: { url: 'https://www.tablecheck.com/en/reservations/7f2a', title: 'Reservation confirmed – Gion Karyo | TableCheck', type: 'FoodEstablishmentReservation',
    text: 'Your reservation is confirmed. Gion Karyo. Friday 16 Oct 2026, 19:00. 2 guests. Kaiseki course. Reservation ID 7F2A.' } },
  { id: 'expense-amazon', expect: 'expense', page: { url: 'https://www.amazon.co.jp/gp/your-account/order-details?orderID=249-1234567', title: '注文の詳細 - Amazon.co.jp', type: 'Order',
    text: '注文日 2026年10月9日 注文番号 249-1234567 モバイルバッテリー 10000mAh ¥3,280 配送料 ¥0 注文合計 ¥3,280 お支払い方法 VISA 下4桁 4242' } },
  { id: 'expense-uber', expect: 'expense', page: { url: 'https://riders.uber.com/trips/abc', title: 'Your Thursday evening trip with Uber', type: 'website',
    text: 'Thanks for riding, Hanako. Total ¥2,640. Trip fare ¥2,400, booking fee ¥240. Paid with Apple Pay. Kyoto Station → Gion Shijo, 15 Oct 2026 21:12.' } },
  { id: 'expense-apple', expect: 'expense', page: { url: 'https://reportaproblem.apple.com/receipt/MS1234', title: 'Your receipt from Apple', type: 'website',
    text: 'Receipt. Order ID MS1234. iCloud+ 200 GB monthly ¥400. Billed to VISA ****4242. Date 1 Oct 2026.' } },
  { id: 'expense-taobao-zh', expect: 'expense', page: { url: 'https://buyertrade.taobao.com/trade/detail/trade_item_detail.htm?bizOrderId=301', title: '订单详情 - 淘宝网', type: 'website',
    text: '交易成功 订单编号 301 旅行收纳袋 7件套 实付款 ¥39.90 付款时间 2026-10-08 22:31 支付宝' } },
  { id: 'expense-suica', expect: 'expense', page: { url: 'https://www.jreast.co.jp/mobilesuica/receipt', title: 'モバイルSuica チャージ領収書', type: 'website',
    text: '領収書 2026年10月15日 チャージ金額 3,000円 お支払い方法 Apple Pay 上記正に領収いたしました' } },
  { id: 'other-news', expect: 'other', page: { url: 'https://www.japantimes.co.jp/news/2026/10/09/kyoto-tourism-tax/', title: 'Kyoto to raise accommodation tax next year', type: 'NewsArticle',
    text: 'Kyoto city council approved a plan on Thursday to raise its accommodation tax, citing overtourism. The new rates take effect in March.' } },
  { id: 'other-youtube', expect: 'other', page: { url: 'https://www.youtube.com/watch?v=abc', title: 'Lo-fi beats to study to - YouTube', type: 'video.other',
    text: 'Enjoy the videos and music you love, upload original content, and share it all with friends, family, and the world on YouTube.' } },
  { id: 'other-github', expect: 'other', page: { url: 'https://github.com/groue/GRDB.swift', title: 'GitHub - groue/GRDB.swift: A toolkit for SQLite databases', type: 'object',
    text: 'A toolkit for SQLite databases, with a focus on application development. Swift 6, iOS 13+.' } },
  { id: 'other-weather', expect: 'other', page: { url: 'https://weather.com/weather/tenday/l/Kyoto', title: 'Kyoto 10-Day Weather Forecast', type: 'website',
    text: 'Thu 15 | 24°/16° Partly cloudy. Fri 16 | 22°/15° Rain. Sat 17 | 21°/13° Sunny.' } },
  { id: 'other-login', expect: 'other', page: { url: 'https://www.example-air.com/members/login', title: 'Sign in', type: '',
    text: 'Sign in to your account. Email. Password. Forgot password?' } },
];

const rows: { id: string; expect: ShareIntent; got: ShareIntent; pass: boolean; raw: unknown; ms: number }[] = [];
let tokens = 0;
for (const c of cases) {
  let raw: unknown = null;
  const call = {
    fetch: (async (input: RequestInfo | URL, init?: RequestInit) => {
      const response = await fetch(input, init);
      raw = await response.clone().json().catch(() => null);
      return response;
    }) as typeof fetch,
    config: JEV,
    onTokens: (n: number) => { tokens += n; },
  };
  const started = Date.now();
  const got = await routeShare(call, { ...c.page, note: c.note ?? '', target: c.target ?? (c.id.startsWith('expense') ? daily : trip) }, AbortSignal.timeout(15_000));
  rows.push({ id: c.id, expect: c.expect, got, pass: got === c.expect, raw, ms: Date.now() - started });
  console.log(`${got === c.expect ? 'PASS' : 'FAIL'} ${c.id}: expected ${c.expect}, got ${got}`);
}

const passed = rows.filter(r => r.pass).length;
const byIntent = Object.fromEntries((['place', 'booking', 'expense', 'other'] as const).map(intent => {
  const group = rows.filter(r => r.expect === intent);
  return [intent, `${group.filter(r => r.pass).length}/${group.length}`];
}));
const fellBack = rows.filter(r => r.got === 'other' && r.expect !== 'other').length;
const wrongCard = rows.filter(r => r.got !== 'other' && r.got !== r.expect).length;
console.log(`\n${passed}/${rows.length} correct; by intent ${JSON.stringify(byIntent)}; fell back to other ${fellBack}; wrong non-other ${wrongCard}; input tokens ${tokens}`);
save(out, { date: new Date().toISOString(), model: JEV.model, passed, total: rows.length, byIntent, fellBack, wrongCard, tokens, rows });

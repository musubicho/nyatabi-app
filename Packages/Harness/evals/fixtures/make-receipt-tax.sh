#!/bin/bash
# Synthetic receipts for evals/receipt-tax.ts; not real purchases.
set -euo pipefail
cd "$(dirname "$0")"
FONT="/System/Library/Fonts/Hiragino Sans GB.ttc"

receipt() {
  local out=$1; shift
  local args=() y=60
  while [ $# -gt 0 ]; do
    args+=(-gravity northwest -annotate "+48+$y" "$1")
    [ -n "$2" ] && args+=(-gravity northeast -annotate "+48+$y" "$2")
    y=$((y + 52)); shift 2
  done
  magick -size 640x$((y + 60)) xc:white -font "$FONT" -fill '#111111' -pointsize 30 "${args[@]}" -quality 90 "$out"
}

receipt receipt-tax-added.png \
  '鳥貴族 四条河原町店' '' '2026/09/22 19:40' '' '' '' \
  '生ビール ×2' '¥1,100' '焼き鳥盛り合わせ' '¥980' '枝豆' '¥420' '' '' \
  '小計' '¥2,500' '外税 10%' '¥250' '合計' '¥2,750' '' '' \
  'お預り クレジット' '¥2,750' 'VISA ************1234' ''

receipt receipt-tax-included.png \
  'ローソン 四条烏丸店' '' '2026/09/23 08:12' '' '' '' \
  'おにぎり 鮭 軽' '¥172' '緑茶 軽' '¥151' 'ビール' '¥283' '' '' \
  '合計' '¥606' '(8%対象 ¥323  内消費税 ¥23)' '' '(10%対象 ¥283  内消費税 ¥25)' '' '' '' \
  'JCB ****8812' '¥606' '軽 = 軽減税率対象' ''

receipt receipt-tax-cash.png \
  '一蘭 京都河原町店' '' '2026/09/24 13:05' '' '' '' \
  '天然とんこつラーメン ×2' '¥1,960' '' '' \
  '合計' '¥1,960' '(内消費税 10% ¥178)' '' '' '' \
  '現金' '¥2,000' 'お釣り' '¥40'

receipt receipt-tax-per-item.png \
  '無印良品 京都BAL' '' '2026/09/22 15:10' '' '' '' \
  'ノート' '税込¥330' '  税抜¥300  税¥30' '' 'ボールペン' '税込¥165' '  税抜¥150  税¥15' '' '' '' \
  '合計' '¥495' '(内消費税等 ¥45)' '' '' '' \
  'MASTER' '¥495' 'XXXX-XXXX-XXXX-5555' ''

receipt receipt-tax-free.png \
  'ドン・キホーテ 道頓堀店' '' '2026/09/24 21:30' '' '免税 TAX-FREE' '' '' '' \
  '化粧水' '¥3,000' 'お菓子 アソート' '¥1,200' '' '' \
  '合計' '¥4,200' '消費税' '¥0' '' '' \
  '現金' '¥5,000' 'お釣り' '¥800'

receipt receipt-tax-discount.png \
  'フレスコ 四条店' '' '2026/09/23 18:40' '' '' '' \
  '牛乳' '¥250' 'パン' '¥300' '値引' '-¥50' '' '' \
  '小計' '¥500' '外税 8%' '¥40' '合計' '¥540' '' '' \
  '現金' '¥1,000' 'お釣り' '¥460'

receipt receipt-tax-us.png \
  "Joe's Pizza  Broadway" '' '09/20/2026 13:05' '' '' '' \
  'Cheese Slice x2' '\$7.00' 'Soda' '\$2.50' '' '' \
  'Subtotal' '\$9.50' 'Sales Tax 8.875%' '\$0.84' 'Total' '\$10.34' '' '' \
  'VISA ending 4242' '\$10.34'

receipt receipt-tax-eu.png \
  'Café de Flore' '' '20/09/2026 09:15' '' '' '' \
  'Café crème' '6,50 €' 'Croissant' '3,00 €' '' '' \
  'TOTAL TTC' '9,50 €' 'dont TVA 10%' '0,86 €' '' '' \
  'Mastercard **** 1111' '9,50 €'

receipt receipt-tax-alipay.png \
  '瑞幸咖啡 上海南京西路店' '' '2026-09-19 08:20' '' '' '' \
  '生椰拿铁 大杯' '¥15.90' '可颂' '¥9.90' '' '' \
  '实付' '¥25.80' '支付方式' '支付宝'

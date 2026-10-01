#!/bin/bash
# Synthetic booking confirmations for evals/booking.ts and BookingUITests; not real orders.
set -euo pipefail
cd "$(dirname "$0")"
FONT="/System/Library/Fonts/Hiragino Sans GB.ttc"

hotel() {
  magick -size 750x1334 xc:'#F4F5F7' -font "$FONT" \
    -fill '#1F8A4C' -draw 'rectangle 0,0 750,220' -fill white -pointsize 44 -gravity northwest -annotate +48+70 '预订成功' \
    -pointsize 26 -annotate +48+140 '酒店已确认，入住时出示确认号即可' \
    -fill white -draw 'roundrectangle 24,250 726,1000 20,20' -fill '#111111' \
    -pointsize 38 -annotate +56+290 'Hotel Collective' \
    -fill '#666666' -pointsize 24 -annotate +56+350 '冲绳县那霸市松山 2-5-1' \
    -fill '#111111' -pointsize 28 -annotate +56+430 '入住  2026年11月1日（周日）15:00 后' \
    -annotate +56+490 '退房  2026年11月4日（周三）11:00 前' \
    -fill '#666666' -pointsize 24 -annotate +56+550 '3 晚 · 高级双床房 · 2 位成人 · 含早' \
    -fill '#111111' -pointsize 28 -annotate +56+640 "确认号  $2" \
    -annotate +56+700 '入住人  小明' \
    -fill '#DDDDDD' -draw 'line 56,770 694,770' \
    -fill '#111111' -pointsize 30 -annotate +56+800 "$3" -fill '#E8590C' -gravity northeast -annotate +56+800 "$4" \
    -gravity northwest -fill '#666666' -pointsize 24 -annotate +56+860 "$5" \
    -annotate +56+910 '取消政策  10月28日前免费取消' \
    -quality 90 "$1"
}

hotel booking-hotel.png 4821 '已付款' 'CN¥2,400' '支付方式  支付宝 · 2026-10-03 21:12'
hotel booking-hotel-unpaid.png 5307 '到店付款' 'JP¥54,000' '房费入住时在前台支付，预订时未扣款'

magick -size 750x1334 xc:'#F4F5F7' -font "$FONT" \
  -fill '#1D4ED8' -draw 'rectangle 0,0 750,220' -fill white -pointsize 44 -gravity northwest -annotate +48+70 '出票成功' \
  -pointsize 26 -annotate +48+140 '电子客票已出，请提前 2 小时到达机场' \
  -fill white -draw 'roundrectangle 24,250 726,1040 20,20' -fill '#111111' \
  -pointsize 30 -annotate +56+290 '2026-11-01 周日  春秋航空 9C8519' \
  -pointsize 52 -annotate +56+360 '08:05' -gravity northeast -annotate +56+360 '11:20' \
  -gravity northwest -pointsize 26 -annotate +56+440 '上海浦东 T2' -gravity northeast -annotate +56+440 '冲绳那霸 国际线' \
  -gravity northwest -fill '#666666' -pointsize 24 -annotate +56+500 '飞行 2 小时 15 分 · 当地时间' \
  -fill '#111111' -pointsize 28 -annotate +56+580 '乘机人  小明 / 小周' \
  -annotate +56+640 '订单号  K7Q2XM' \
  -annotate +56+700 '票号  781-2345678901 / 781-2345678902' \
  -fill '#DDDDDD' -draw 'line 56,770 694,770' \
  -fill '#111111' -pointsize 30 -annotate +56+800 '实付' -fill '#E8590C' -gravity northeast -annotate +56+800 'CN¥3,280' \
  -gravity northwest -fill '#666666' -pointsize 24 -annotate +56+860 '支付时间  2026-10-02 12:40 · 微信支付' \
  -annotate +56+910 '含税费 · 2 张成人票' \
  -quality 90 booking-flight.png

#!/bin/bash
set -euo pipefail
UDID=${1:?usage: capture.sh <owned-udid> [locale] [slide-id]}
ONLY_LOCALE=${2:-}
ONLY_SLIDE=${3:-}
ROOT=$(cd "$(dirname "$0")" && pwd)
BUNDLE=dev.innei.musubicho
MEDIA=~/git/innei-repo/nyatabi-promo/assets/generated

media() {
  xcrun simctl terminate "$UDID" $BUNDLE 2>/dev/null || true
  local container
  container=$(xcrun simctl get_app_container "$UDID" $BUNDLE data)
  mkdir -p "$container/Documents/promo"
  if [ "$1" = bangkok ]; then
    for file in flight-confirmation-zh.png bangkok-receipt.jpg electricity-bill-zh.png bangkok-{1..8}.jpg; do cp "$MEDIA/$file" "$container/Documents/promo/"; done
  else
    for file in flight-confirmation.png ramen-receipt.jpg electricity-bill.png kyoto-{1..8}.jpg; do cp "$MEDIA/$file" "$container/Documents/promo/"; done
  fi
}

shot() {
  local locale=$1 slide=$2 zone=$3 scene=$4 wait=$5
  shift 5
  [ -n "$ONLY_SLIDE" ] && [ "$ONLY_SLIDE" != "$slide" ] && return
  case $locale in
    en-US) language=en; region=en_US; world=kansai; extra=(-AppleICUForce24HourTime YES) ;;
    zh-Hans) language=zh-Hans; region=zh_CN; world=kansai-zh; extra=() ;;
    ja) language=ja; region=ja_JP; world=kansai-ja; extra=() ;;
  esac
  media $world
  xcrun simctl spawn "$UDID" defaults write -g AppleLanguages -array "$language"
  xcrun simctl spawn "$UDID" defaults write -g AppleLocale -string "$region"
  SIMCTL_CHILD_TZ=$zone xcrun simctl launch "$UDID" $BUNDLE -debug-fresh -onboarded YES -footprint.introShown YES -account-signed-out \
    -developer.sandbox YES -developer.enabled '<false/>' -AppleLanguages "($language)" -AppleLocale $region ${extra[@]+"${extra[@]}"} \
    -promo-still -promo-world $world -promo $scene > /dev/null
  sleep "$wait"
  while [ $# -gt 0 ]; do
    sim-use tap --udid "$UDID" "$@" > /dev/null
    shift $#
    sleep 2.5
  done
  mkdir -p "$ROOT/captures/$locale"
  xcrun simctl io "$UDID" screenshot "$ROOT/captures/$locale/$slide.png" 2> /dev/null
  echo "$locale/$slide"
}

xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularBars 4 --batteryState discharging --batteryLevel 100
xcrun simctl ui "$UDID" appearance light
xcrun simctl privacy "$UDID" grant location-always $BUNDLE || true
xcrun simctl privacy "$UDID" grant photos $BUNDLE || true
for locale in zh-Hans; do
  [ -n "$ONLY_LOCALE" ] && [ "$ONLY_LOCALE" != "$locale" ] && continue
  trip=Asia/Tokyo
  shot $locale 01-receipt $trip ep2-snap 17 --id receipt-open-expense
  shot $locale 02-ai-plan $trip ep1-plan 19
  shot $locale 03-footprints $trip shot-days 8 --point 127,166
  shot $locale 04-share-card $trip shot-share 12
  shot $locale 05-overview $trip shot-overview 7
  shot $locale 06-day-map $trip shot-map 9
  shot $locale 07-group-chat $trip shot-chat 7
  shot $locale 08-settle $trip shot-settle 7
  shot $locale 09-spending $trip shot-stats 7
  shot $locale 10-daily America/Los_Angeles ep4-sync 15
done

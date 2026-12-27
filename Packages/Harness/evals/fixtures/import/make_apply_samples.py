# More synthetic import samples for evals/file-import-apply.ts, in the layouts real exports use, each with
# <file>.expected.json: the expenses the ledger should end up with and how many data rows should be skipped.
# Regenerate: uv run --with openpyxl python make_apply_samples.py
import datetime, json
from openpyxl import Workbook


def expected(name, expenses, skipped, **meta):
    json.dump({"expenses": expenses, "skipped": skipped, **meta}, open(f"{name}.expected.json", "w"), ensure_ascii=False, indent=1)


def alone(date, amount, currency, who, time=None):
    row = {"date": date, "amount": amount, "currency": currency, "payer": who, "split": {who: amount}}
    if time: row["time"] = time
    return row


# 支付宝 bill export: GBK, a preamble and a footer around the table, income, 不计收支 moves, a closed order and its refund.
alipay_rows = [
    ("2026-11-01 08:12:33", "餐饮美食", "肯德基", "早餐套餐", "支出", "23.50", "花呗", "交易成功"),
    ("2026-11-01 12:40:02", "餐饮美食", "老乡鸡(徐汇店)", "午餐", "支出", "36.00", "余额宝", "交易成功"),
    ("2026-11-02 19:05:47", "交通出行", "上海地铁", "地铁出行", "支出", "4.00", "余额宝", "交易成功"),
    ("2026-11-03 09:30:00", "收入", "某某科技有限公司", "报销款", "收入", "268.00", "", "交易成功"),
    ("2026-11-03 21:16:10", "日用百货", "盒马鲜生", "牛奶 鸡蛋 青菜", "支出", "58.70", "招商银行信用卡(1234)", "交易成功"),
    ("2026-11-04 14:02:51", "服饰装扮", "优衣库官方旗舰店", "摇粒绒外套", "支出", "199.00", "花呗", "交易关闭"),
    ("2026-11-05 10:11:12", "退款", "优衣库官方旗舰店", "退款-摇粒绒外套", "不计收支", "199.00", "花呗", "退款成功"),
    ("2026-11-05 18:22:05", "投资理财", "余额宝", "余额宝-自动转入", "不计收支", "500.00", "招商银行储蓄卡(5678)", "交易成功"),
    ("2026-11-06 20:48:30", "餐饮美食", "瑞幸咖啡", "生椰拿铁", "支出", "9.90", "余额宝", "交易成功"),
    ("2026-11-07 11:03:44", "充值缴费", "国家电网", "电费 11月", "支出", "152.36", "余额宝", "交易成功"),
]
lines = [
    "------------------------------------------------------------------------------------",
    "导出信息：",
    "姓名：小明",
    "支付宝账户：xm***@example.com",
    "起始时间：[2026-11-01 00:00:00]    终止时间：[2026-11-07 23:59:59]",
    "导出交易类型：[全部]",
    "导出时间：[2026-11-08 09:00:00]",
    "共10笔记录",
    "收入：1笔 268.00元",
    "支出：7笔 683.46元",
    "不计收支：2笔 699.00元",
    "",
    "特别提示：",
    "1.本回单内容可表明支付宝受理了相关交易申请；",
    "2.本回单不作为收款方发货依据；",
    "------------------------支付宝（中国）网络技术有限公司  电子客户回单------------------------",
    "交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,",
]
for i, (at, cat, who, what, io, amount, method, state) in enumerate(alipay_rows):
    lines.append(f"{at},{cat},{who},{'/'},{what},{io},{amount},{method},{state},\t2026110{i}2200147{i:04d}\t,\tT2026{i:06d}\t,,")
open("alipay-bill-gbk.csv", "w", encoding="gbk", newline="\r\n").write("\n".join(lines) + "\n")
first = 18  # sheet row of the first data row
expected("alipay-bill-gbk.csv",
         [alone(at[:10], amount, "CNY", "小明", at[11:16]) for at, _, _, _, io, amount, _, state in alipay_rows if io == "支出" and state == "交易成功"],
         skipped=4, rows={"first": first, "last": first + len(alipay_rows) - 1})

# 微信支付 bill (xlsx since 2023): a 16-row preamble, amounts as "¥" text, a friend's transfer and a red packet.
wb = Workbook()
ws = wb.active; ws.title = "Sheet1"
for line in ["微信支付账单明细", "微信昵称：[小明]", "起始时间：[2026-11-10 00:00:00] 终止时间：[2026-11-14 23:59:59]", "导出类型：[全部]",
             "导出时间：[2026-11-15 10:21:09]", None, "共8笔记录", "收入：1笔 66.00元", "支出：6笔 410.80元", "中性交易：1笔 200.00元",
             "注：", "1. 充值/提现/理财通购买/零钱通存取/信用卡还款等交易，将计入中性交易", "2. 本明细仅展示当前账单中的交易，不包括已删除的记录",
             "3. 本明细仅供个人对账使用", None, "----------------------微信支付账单明细列表--------------------"]:
    ws.append([line])
ws.append(["交易时间", "交易类型", "交易对方", "商品", "收/支", "金额(元)", "支付方式", "当前状态", "交易单号", "商户单号", "备注"])
wechat_rows = [
    (datetime.datetime(2026, 11, 10, 7, 55, 21), "商户消费", "全家便利店", "饭团 豆浆", "支出", "¥12.80", "零钱", "支付成功"),
    (datetime.datetime(2026, 11, 10, 12, 31, 2), "扫二维码付款", "兰州拉面(漕河泾店)", "/", "支出", "¥28.00", "零钱", "已转账"),
    (datetime.datetime(2026, 11, 11, 19, 3, 40), "转账", "百合", "/", "支出", "¥120.00", "零钱", "对方已收钱"),
    (datetime.datetime(2026, 11, 11, 22, 10, 9), "微信红包", "妈妈", "/", "收入", "¥66.00", "/", "已存入零钱"),
    (datetime.datetime(2026, 11, 12, 8, 45, 0), "商户消费", "滴滴出行", "快车 漕河泾→徐家汇", "支出", "¥31.50", "招商银行信用卡(1234)", "支付成功"),
    (datetime.datetime(2026, 11, 13, 18, 20, 33), "商户消费", "美团外卖", "黄焖鸡米饭", "支出", "¥26.50", "零钱", "支付成功"),
    (datetime.datetime(2026, 11, 14, 9, 0, 0), "零钱提现", "招商银行(5678)", "/", "/", "¥200.00", "零钱", "提现已到账"),
    (datetime.datetime(2026, 11, 14, 15, 12, 47), "商户消费", "万达影城", "电影票 2张", "支出", "¥192.00", "零钱", "支付成功"),
]
for i, (at, kind, who, what, io, amount, method, state) in enumerate(wechat_rows):
    ws.append([at, kind, who, what, io, amount, method, state, f"4200002{i:015d}\t", f"M2026{i:08d}\t", "/"])
    ws.cell(ws.max_row, 1).number_format = "yyyy-mm-dd hh:mm:ss"
wb.save("wechat-bill.xlsx")
expected("wechat-bill.xlsx",
         [alone(at.strftime("%Y-%m-%d"), amount[1:], "CNY", "小明", at.strftime("%H:%M")) for at, kind, _, _, io, amount, _, _ in wechat_rows
          if io == "支出" and kind != "转账"],
         skipped=3, rows={"first": 18, "last": 25})

# 楽天カード statement: Shift_JIS, quoted amounts with thousands separators, foreign use with the local amount and rate,
# a return that cancels a purchase.
rakuten_rows = [
    ("2026/10/03", "ＪＡＬ　ＷＥＢ予約", "本人", "1回払い", "38,600", "", "", ""),
    ("2026/10/05", "TAIPEI 101 OBSERVATORY", "本人", "1回払い", "5,894", "1,200.00", "TWD", "4.911"),
    ("2026/10/05", "DIN TAI FUNG XINYI", "本人", "1回払い", "8,447", "1,720.00", "TWD", "4.911"),
    ("2026/10/06", "EASYCARD TOPUP MRT", "本人", "1回払い", "2,456", "500.00", "TWD", "4.912"),
    ("2026/10/06", "NIKE TAIPEI", "本人", "1回払い", "14,736", "3,000.00", "TWD", "4.912"),
    ("2026/10/07", "ﾎﾃﾙ ﾐﾔｺ ﾀｲﾍﾟｲ", "本人", "1回払い", "52,300", "", "", ""),
    ("2026/10/09", "NIKE TAIPEI (返品)", "本人", "1回払い", "-14,736", "-3,000.00", "TWD", "4.912"),
]
lines = ['"利用日","利用店名・商品名","利用者","支払方法","利用金額","支払手数料","支払総額","現地通貨額","通貨略称","換算レート"']
for at, shop, who, how, amount, local, cur, rate in rakuten_rows:
    lines.append(",".join(f'"{v}"' for v in [at, shop, who, how, amount, "0", amount, local, cur, rate]))
open("rakuten-card-sjis.csv", "w", encoding="shift_jis", newline="\r\n").write("\n".join(lines) + "\n")
kept = [r for r in rakuten_rows if "NIKE" not in r[1]]
expected("rakuten-card-sjis.csv", [alone(at.replace("/", "-"), amount.replace(",", ""), "JPY", "田中", None) for at, _, _, _, amount, *_ in kept],
         skipped=2, note="Foreign rows may be recorded in TWD (local amount) instead of JPY; graded in JPY at the statement's rates.",
         rates={"TWD": "4.911"})

# Settle Up style export from a German phone: Windows-1252, semicolons, decimal commas and thousands dots, dd.MM.yyyy,
# weighted splits, and a transfer.
settle_rows = [
    ("Jonas", "1.234,50", "EUR", "Max|Jonas|Lena", "1|1|1", "Ferienwohnung Garmisch", "12.08.2026", "Ausgabe"),
    ("Lena", "86,40", "EUR", "Max|Jonas|Lena", "1|1|1", "Einkauf Rewe", "12.08.2026", "Ausgabe"),
    ("Max", "57,00", "EUR", "Max|Jonas|Lena", "1|1|1", "Zugspitzbahn Parken", "13.08.2026", "Ausgabe"),
    ("Max", "312,00", "EUR", "Max|Jonas|Lena", "2|1|1", "Zugspitze Tickets (Max zahlt für Freundin mit)", "13.08.2026", "Ausgabe"),
    ("Jonas", "48,90", "EUR", "Jonas|Lena", "1|1", "Bräustüberl Abendessen", "14.08.2026", "Ausgabe"),
    ("Lena", "400,00", "EUR", "Jonas", "1", "Lena an Jonas", "15.08.2026", "Überweisung"),
]
lines = ["Wer hat bezahlt;Betrag;Währung;Für wen;Gewichte;Zweck;Datum;Typ"]
for row in settle_rows:
    lines.append(";".join(row))
open("settleup-de.csv", "w", encoding="cp1252", newline="\r\n").write("\n".join(lines) + "\n")


def weighted(amount, people, weights):
    total, ws_ = float(amount.replace(".", "").replace(",", ".")), [int(w) for w in weights.split("|")]
    return {p: f"{total * w / sum(ws_):.2f}" for p, w in zip(people.split("|"), ws_)}


expected("settleup-de.csv",
         [{"date": "-".join(reversed(d.split("."))), "amount": a.replace(".", "").replace(",", "."), "currency": c, "payer": p, "split": weighted(a, f, w)}
          for p, a, c, f, w, _, d, t in settle_rows if t == "Ausgabe"], skipped=1)

# A family trip sheet made by hand: a merged title that holds the year, dates without a year, "¥" text amounts,
# one column per person with their share (blank is 0), and openpyxl formulas that have no cached value (empty to a reader).
wb = Workbook()
ws = wb.active; ws.title = "国庆成都"
ws.append(["2026 国庆 · 成都家庭游（爸爸 妈妈 小明 小红）"]); ws.merge_cells("A1:H1")
ws.append(["日期", "项目", "总额", "谁付", "爸爸", "妈妈", "小明", "小红"])
family_rows = [
    ("10月1日", "高铁 上海→成都 4张", "¥2,880", "爸爸", 720, 720, 720, 720),
    ("10月1日", "酒店 春熙路 3晚", "¥1,956", "妈妈", 489, 489, 489, 489),
    ("10月2日", "大熊猫基地门票", "¥165", "小明", 55, 55, 55, None),
    ("10月2日", "火锅 晚饭", "¥486", "爸爸", 121.5, 121.5, 121.5, 121.5),
    ("10月3日", "都江堰 一日游包车", "¥600", "小明", 150, 150, 150, 150),
    ("10月3日", "小红 买汉服", "¥328", "妈妈", None, None, None, 328),
    ("10月4日", "宽窄巷子 小吃", "¥92", "小红", 23, 23, 23, 23),
]
for row in family_rows:
    ws.append(list(row))
n = ws.max_row
ws.append(["合计", None, None, None] + [f"=SUM({c}3:{c}{n})" for c in "EFGH"])
ws.append(["人均", None, f"=SUM(E{n + 1}:H{n + 1})/4"])
wb.save("family-wide.xlsx")
expected("family-wide.xlsx",
         [{"date": f"2026-10-0{d[3]}", "amount": t[1:].replace(",", ""), "currency": "CNY", "payer": p,
           "split": {k: f"{v:g}" for k, v in zip(["爸爸", "妈妈", "小明", "小红"], s) if v}} for d, _, t, p, *s in family_rows],
         skipped=0, mayAlsoSkip=[n + 1, n + 2])

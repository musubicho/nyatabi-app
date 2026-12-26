# Synthetic import samples for evals/file-import.ts. Regenerate: uv run --with openpyxl python make_samples.py
import datetime, json
from openpyxl import Workbook

tricount = """Title,Amount,Currency,Exchange rate,Amount in default currency,Paid by,Paid for Ana,Paid for Ben,Paid for Innei,Date & time,Category,Transaction type
Pastéis de Belém,12.60,EUR,1,12.60,Ana,4.20,4.20,4.20,2026-05-02 10:15,Food & drink,Expense
Airbnb Alfama,420.00,EUR,1,420.00,Innei,140.00,140.00,140.00,2026-05-01 15:00,Accommodation,Expense
Tram 28 tickets,9.00,EUR,1,9.00,Ben,3.00,3.00,3.00,2026-05-02 11:30,Transport,Expense
Fado dinner,86.50,EUR,1,86.50,Innei,43.25,0.00,43.25,2026-05-02 21:00,Food & drink,Expense
Sintra day trip,45.10,EUR,1,45.10,Ana,15.03,15.03,15.04,2026-05-03 09:00,Transport,Expense
Ben to Innei,140.00,EUR,1,140.00,Ben,0.00,0.00,140.00,2026-05-04 18:00,,Money transfer
"""
open("tricount-lisbon.csv", "w", encoding="utf-8").write(tricount)

suishouji = """交易类型,日期,一级分类,二级分类,账户,金额,成员,商家,备注
支出,2026/11/03 12:30,食品酒水,早午晚餐,微信,38.50,本人,兰州拉面,
支出,2026/11/03 19:10,行车交通,打车租车,支付宝,26.00,本人,滴滴出行,下雨
收入,2026/11/05 09:00,职业收入,工资收入,招商银行,12000.00,本人,,11月工资
支出,2026/11/06 20:45,购物消费,日常用品,支付宝,129.90,本人,盒马鲜生,纸巾 洗衣液
转账,2026/11/07 10:00,,,招商银行,500.00,本人,,转入支付宝
支出,2026/11/08 13:05,食品酒水,水果零食,微信,15.80,本人,便利蜂,
"""
open("suishouji-daily-gbk.csv", "w", encoding="gbk").write(suishouji)

wb = Workbook()
cost = wb.active; cost.title = "费用"
cost.append(["日期", "项目", "金额（日元）", "谁付的", "备注"])
cost.append([datetime.date(2026, 10, 20), "关西机场 → 京都 Haruka", 7200, "小明", "两人"])
cost.append([datetime.date(2026, 10, 20), "町家民宿 3 晚", 54000, "百合", ""])
cost.append([datetime.date(2026, 10, 21), "伏见稻荷 早餐", 1860, "小明", ""])
cost.append([datetime.date(2026, 10, 22), "岚山 汤豆腐", 8400, "百合", ""])
cost.append(["合计", None, "=SUM(C2:C5)", None, None])
plan = wb.create_sheet("行程")
plan.append(["日期", "时间", "安排", "备注"])
plan.append([datetime.date(2026, 10, 20), datetime.time(14, 0), "入住町家民宿", "check-in 15:00 后"])
plan.append([datetime.date(2026, 10, 21), datetime.time(7, 30), "伏见稻荷大社", "早去人少"])
plan.append([datetime.date(2026, 10, 22), datetime.time(10, 0), "岚山竹林", ""])
plan.append([datetime.date(2026, 10, 23), datetime.time(11, 0), "退房 回国", "KIX 15:40"])
wb.save("kyoto-plan.xlsx")

# What the app's reader returns for kyoto-plan.xlsx (checked by TableFileTests.evalSampleMatchesItsRows).
rows = {"费用": [["日期", "项目", "金额（日元）", "谁付的", "备注"],
                ["2026-10-20", "关西机场 → 京都 Haruka", "7200", "小明", "两人"],
                ["2026-10-20", "町家民宿 3 晚", "54000", "百合"],
                ["2026-10-21", "伏见稻荷 早餐", "1860", "小明"],
                ["2026-10-22", "岚山 汤豆腐", "8400", "百合"],
                ["合计"]],
        "行程": [["日期", "时间", "安排", "备注"],
                ["2026-10-20", "14:00", "入住町家民宿", "check-in 15:00 后"],
                ["2026-10-21", "07:30", "伏见稻荷大社", "早去人少"],
                ["2026-10-22", "10:00", "岚山竹林"],
                ["2026-10-23", "11:00", "退房 回国", "KIX 15:40"]]}
json.dump(rows, open("kyoto-plan.rows.json", "w", encoding="utf-8"), ensure_ascii=False, indent=1)

# A long Splitwise export: 640 data rows over 40 days, so a script must page through read_file. Every 37th row is a
# repayment; most splits are three ways, every 5th is Innei and Alice only. The expected rows go to splitwise-long.expected.json.
import csv, io
people = ["Innei", "Alice", "Bob"]
merchants = ["Lawson", "FamilyMart", "Ichiran", "JR ticket", "Taxi", "Matsuya", "Don Quijote", "Starbucks", "Museum", "Onsen"]
out = io.StringIO(); w = csv.writer(out, lineterminator="\n")
w.writerow(["Date", "Description", "Category", "Cost", "Currency"] + people)
expected, skipped, balance = [], [], {p: 0 for p in people}
for i in range(640):
    row = i + 2
    date = (datetime.date(2026, 9, 1) + datetime.timedelta(days=i // 16)).isoformat()
    if i % 37 == 36:
        amount = 3000 + (i % 7) * 100
        net = {"Innei": amount, "Alice": -amount, "Bob": 0}
        w.writerow([date, "Alice paid Innei", "Payment", amount, "JPY"] + [net[p] for p in people])
        skipped.append(row)
    else:
        payer = people[i % 3]
        sharers = ["Innei", "Alice"] if i % 5 == 4 else people
        amount = (300 + (i * 97) % 9000) // (len(sharers) * 10) * len(sharers) * 10
        share = amount // len(sharers)
        net = {p: (amount if p == payer else 0) - (share if p in sharers else 0) for p in people}
        w.writerow([date, f"{merchants[i % len(merchants)]} #{i + 1}", "General", amount, "JPY"] + [net[p] for p in people])
        expected.append({"row": row, "date": date, "amount": str(amount), "currency": "JPY", "payer": payer, "split": {p: str(share) for p in sharers}})
    for p in people: balance[p] += net[p]
w.writerow([])
w.writerow([(datetime.date(2026, 9, 1) + datetime.timedelta(days=40)).isoformat(), "Total balance", " ", " ", "JPY"] + [balance[p] for p in people])
skipped.append(640 + 3)
open("splitwise-long.csv", "w", encoding="utf-8").write(out.getvalue())
json.dump({"expenses": expected, "skipped": skipped}, open("splitwise-long.expected.json", "w"), indent=0)

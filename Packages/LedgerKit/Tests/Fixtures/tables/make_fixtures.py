# Regenerates the table fixtures: uv run --with openpyxl python make_fixtures.py
import datetime, zipfile
from openpyxl import Workbook

wb = Workbook()
ws = wb.active; ws.title = "旅费"
ws.append(["日期", "项目", "金额", "币种", "付款人", "备注"])
ws.append([datetime.date(2026, 9, 12), "一兰拉面", 2980, "JPY", "小林", "含税"])
ws.append([datetime.datetime(2026, 9, 12, 19, 30), "Lawson 便利店", 1620.5, "JPY", "Alice", None])
ws.append([datetime.date(2026, 9, 13), "酒店 \"押金\"", 15000, "JPY", "小林", "多行\n备注"])
ws2 = wb.create_sheet("行程")
ws2.append(["Day", "Time", "Plan"])
ws2.append([1, datetime.time(9, 0), "伏見稲荷"])
ws2["A4"] = "gap row"
wb.save("openpyxl.xlsx")

# Excel-style: shared strings with rich runs, the 1904 date system, a built-in date format (14), booleans, a cached
# formula string, an error cell, a skipped cell and a skipped row, sheets listed out of file order.
NS = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
REL = 'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"'
files = {
  "[Content_Types].xml": '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>',
  "_rels/.rels": '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  "xl/workbook.xml": f'<?xml version="1.0"?><workbook {NS} {REL}><workbookPr date1904="1"/><sheets><sheet name="Expenses" sheetId="1" r:id="rId7"/><sheet name="Notes" sheetId="2" r:id="rId3"/></sheets></workbook>',
  "xl/_rels/workbook.xml.rels": '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId3" Type="x/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId7" Type="x/worksheet" Target="/xl/worksheets/sheet2.xml"/><Relationship Id="rId9" Type="x/sharedStrings" Target="sharedStrings.xml"/></Relationships>',
  "xl/sharedStrings.xml": f'<?xml version="1.0"?><sst {NS} count="4" uniqueCount="4"><si><t>Date</t></si><si><r><rPr><b/></rPr><t>Ich</t></r><r><t xml:space="preserve">iran &amp; co</t></r></si><si><t>Amount</t></si><si><t>Paid</t></si></sst>',
  "xl/styles.xml": f'<?xml version="1.0"?><styleSheet {NS}><cellXfs count="3"><xf numFmtId="0"/><xf numFmtId="14" applyNumberFormat="1"/><xf numFmtId="4"/></cellXfs></styleSheet>',
  # Notes: the second sheet in the workbook but sheet1.xml on disk.
  "xl/worksheets/sheet1.xml": f'<?xml version="1.0"?><worksheet {NS}><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>only note</t></is></c></row></sheetData></worksheet>',
  # Expenses. 1904 system: serial 44000 is 2024-06-20; 44000.5 is noon. Row 3 is missing; C4 is skipped.
  "xl/worksheets/sheet2.xml": f'<?xml version="1.0"?><worksheet {NS}><sheetData>'
    '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c><c r="D1" t="s"><v>3</v></c></row>'
    '<row r="2"><c r="A2" s="1"><v>44000</v></c><c r="B2" t="str"><f>"Lunch "&amp;"set"</f><v>Lunch set</v></c><c r="C2" s="2"><v>1234.5</v></c><c r="D2" t="b"><v>1</v></c></row>'
    '<row r="4"><c r="A4" s="1"><v>44000.5</v></c><c r="B4" t="e"><v>#DIV/0!</v></c><c r="D4" t="b"><v>0</v></c></row>'
    '</sheetData></worksheet>',
}
with zipfile.ZipFile("excel-style.xlsx", "w", zipfile.ZIP_DEFLATED) as z:
    for name, text in files.items():
        z.writestr(name, text.encode())

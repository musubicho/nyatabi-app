import Foundation
import GRDB
import LedgerDomain

public enum LedgerExportError: LocalizedError {
    case missingLedger, missingRates([String]), tooLarge, invalidData
    public var errorDescription: String? {
        switch self {
        case .missingLedger: String(localized: "The ledger no longer exists", bundle: .module)
        case .missingRates(let codes): String(localized: "Add exchange rates in ledger settings first: \(codes.formatted(.list(type: .and)))", bundle: .module)
        case .tooLarge: String(localized: "The ledger is too large for an Excel spreadsheet and can't be exported", bundle: .module)
        case .invalidData: String(localized: "The ledger data is incomplete, so an accurate spreadsheet couldn't be created", bundle: .module)
        }
    }
}

extension LedgerStore {
    /// A single read transaction captures the report. No database writes or network access.
    public func exportXLSX(ledgerId: EntityID, to url: URL) throws {
        let snapshot = try writer.read { db in
            guard let ledger = try Ledger.fetchOne(db, key: ledgerId), ledger.deletedAt == nil else { throw LedgerExportError.missingLedger }
            let expenses = try Expense.filter(Column("ledgerId") == ledgerId && Column("deletedAt") == nil).order(Column("occurredAt"), Column("id")).fetchAll(db)
            let lines = try ExpenseLine.fetchAll(db, sql: "SELECT l.* FROM expenseLine l JOIN expense e ON e.id=l.expenseId WHERE e.ledgerId=? AND e.deletedAt IS NULL ORDER BY l.sortOrder, l.id", arguments: [ledgerId])
            let consumers = try LineConsumer.fetchAll(db, sql: "SELECT c.* FROM lineConsumer c JOIN expenseLine l ON l.id=c.lineId JOIN expense e ON e.id=l.expenseId WHERE e.ledgerId=? AND e.deletedAt IS NULL", arguments: [ledgerId])
            let payments = try ExpensePayment.fetchAll(db, sql: "SELECT p.* FROM expensePayment p JOIN expense e ON e.id=p.expenseId WHERE e.ledgerId=? AND e.deletedAt IS NULL", arguments: [ledgerId])
            let transfers = try Transfer.filter(Column("ledgerId") == ledgerId && Column("deletedAt") == nil).order(Column("occurredAt"), Column("id")).fetchAll(db)
            let people = try Participant.filter(Column("ledgerId") == ledgerId).fetchAll(db)
            let referenced = Set(consumers.map(\.participantId) + payments.map(\.participantId) + transfers.flatMap { [$0.fromParticipantId, $0.toParticipantId] })
            let members = people.filter { $0.deletedAt == nil || referenced.contains($0.id) }.sorted { $0.id.description < $1.id.description }
            guard referenced.isSubset(of: Set(members.map(\.id))) else { throw LedgerExportError.invalidData }
            return LedgerExportSnapshot(ledger: ledger, members: members, expenses: expenses, lines: lines, consumers: consumers, payments: payments, transfers: transfers,
                                        rates: try Self.fetchRates(db, ledgerId: ledgerId), receipts: try Receipt.filter(Column("ledgerId") == ledgerId).fetchAll(db))
        }
        let data = try snapshot.workbook().data()
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }
}

private struct LedgerExportSnapshot {
    let ledger: Ledger
    let members: [Participant]
    let expenses: [Expense]
    let lines: [ExpenseLine]
    let consumers: [LineConsumer]
    let payments: [ExpensePayment]
    let transfers: [Transfer]
    let rates: [ExchangeRate]
    let receipts: [Receipt]

    func workbook() throws -> XLSXWorkbook {
        typealias Cell = XLSXWorkbook.Cell
        let col = XLSXWorkbook.column
        let n = members.count
        guard n > 0, 12 + 3 * n <= 16_384, n * n + 20 < 1_048_576 else { throw LedgerExportError.tooLarge }
        let target = ledger.settlementCurrency
        let digits = Currency.exponent(for: target)
        let currencies = Set(expenses.map(\.currency) + transfers.map(\.currency) + [target]).sorted()
        var exchange = Dictionary(uniqueKeysWithValues: rates.map { ($0.currency, $0.rate) }); exchange[target] = 1
        let missing = currencies.filter { exchange[$0] == nil || exchange[$0]! <= 0 }
        guard missing.isEmpty else { throw LedgerExportError.missingRates(missing) }
        func value(_ minor: Int64, _ currency: String) -> Decimal { Money(minor: minor, currency: currency).decimal }
        func converted(_ minor: Int64, _ currency: String) -> Decimal { Money(minor: minor, currency: currency).converted(to: target, rate: exchange[currency]!).decimal }
        func moneyStyle(_ currency: String, parent: Bool = false) -> Int {
            switch Currency.exponent(for: currency) { case 0: parent ? 12 : 8; case 3: parent ? 13 : 10; default: parent ? 7 : 1 }
        }
        func sum(_ refs: [String]) -> String {
            if refs.isEmpty { return "0" }
            if refs.count > 200 { return sum(stride(from: 0, to: refs.count, by: 200).map { sum(Array(refs[$0..<min($0+200,refs.count)])) }) }
            return "SUM(\(refs.joined(separator: ",")))"
        }
        func rounded(_ formula: String, _ currency: String) -> String { "ROUND(\(formula),\(Currency.exponent(for: currency)))" }
        let memberLabels = members.map { person in
            members.filter { $0.name == person.name }.count > 1 ? "\(person.name) · \(person.id.description.suffix(6))" : person.name
        }
        let overviewName = String(localized: "Overview", bundle: .module)
        let detailName = String(localized: "Expenses and Items", bundle: .module)
        let repayName = String(localized: "Repayments", bundle: .module)
        let settingsName = String(localized: "Data Settings", bundle: .module)
        let bill = "bill"
        let owes = String(localized: "\("@@") owes", bundle: .module)
        func owing(_ name: String) -> String { owes.replacingOccurrences(of: "@@", with: name) }
        func memberRef(_ index: Int) -> String { "'\(settingsName)'!$B$\(6 + index)" }
        func rateRef(_ currency: String) -> String { "'\(settingsName)'!$E$\(6 + currencies.firstIndex(of: currency)!)" }
        func date(_ date: Date, zone: String = TimeZone.current.identifier) -> String {
            let formatter = DateFormatter();formatter.locale = Locale(identifier: "en_US_POSIX");formatter.timeZone = TimeZone(identifier: zone);formatter.dateFormat = "yyyy-MM-dd HH:mm"
            return formatter.string(from: date)
        }
        let noteCol = 9 + n
        let originalCol = noteCol + 3
        let paidCol = originalCol + n
        let kindCol = paidCol + n
        let overview = XLSXWorkbook.Sheet(overviewName, widths: [22,20,20,20,20,20,18,18,18])
        let detail = XLSXWorkbook.Sheet(detailName, widths: [32,23,9,12,18,18,20,28] + Array(repeating: 19, count: n) + [36] + Array(repeating: 18, count: 3 + 2 * n))
        let repay = XLSXWorkbook.Sheet(repayName, widths: [23,25,25,18,12,18,20,40,22])
        let settings = XLSXWorkbook.Sheet(settingsName, widths: [36,25,22,20,22] + Array(repeating: 20, count: max(0,n-2)))
        let sheets = [overview,detail,repay,settings]
        var book = XLSXWorkbook(sheets: sheets)
        book.names = ["Members": "'\(settingsName)'!$B$6:$B$\(5+n)", "Currencies": "'\(settingsName)'!$D$6:$D$\(5+currencies.count)"]
        for i in 0..<n { detail[4,originalCol+i] = .text(members[i].id.description);detail[4,paidCol+i] = .text(members[i].id.description) }
        detail.hiddenColumns = Set((noteCol+1)...kindCol);repay.hiddenColumns = [9];overview.hiddenColumns = [8,9]
        for sheet in sheets { sheet.title(1, sheet.name, through: min(7,sheet.widths.count));sheet.title(2,String(localized: "Musubicho · \(ledger.name) · settled in \(target)", bundle: .module),through:min(7,sheet.widths.count),style:3) }
        detail.title(3,String(localized: "Amounts are line subtotals; quantities aren't multiplied again. Light parent rows total their items. Edit shares and payment ratios in “\(settingsName)”.", bundle: .module),through:noteCol,style:3)
        detail.header(5,[String(localized: "Expense / Item", bundle: .module),String(localized: "Date", bundle: .module),String(localized: "Qty", bundle: .module),String(localized: "Original Currency", bundle: .module),String(localized: "Original Amount", bundle: .module),String(localized: "Rate → \(target)", bundle: .module),String(localized: "In \(target)", bundle: .module),String(localized: "Paid By", bundle: .module)] + memberLabels.map(owing) + [String(localized: "Receipt / Note", bundle: .module)],numeric:Set([3,5,6,7] + Array(9..<noteCol)))
        for i in 0..<n { detail[5,9+i] = .formula("SUBSTITUTE(\"\(owes)\",\"@@\",\(memberRef(i)))",text:owing(memberLabels[i]),style:5) }
        repay.title(3,String(localized: "Repayments that actually happened, with 100 spare rows for new ones. Fill in the date, both people, and the amount; the settlement currency is the default.", bundle: .module),through:8,style:3)
        repay.header(5,[String(localized: "Date", bundle: .module),String(localized: "Payer", bundle: .module),String(localized: "Payee", bundle: .module),String(localized: "Original Amount", bundle: .module),String(localized: "Original Currency", bundle: .module),String(localized: "Rate → \(target)", bundle: .module),String(localized: "In \(target)", bundle: .module),String(localized: "Note", bundle: .module)],numeric:[4,6,7])
        settings.title(3,String(localized: "A share of 0 means not included; exact amounts use the original currency; item-ratio rows follow the items. Editing the spreadsheet doesn't change the app.", bundle: .module),through:settings.widths.count,style:3)
        settings.header(5,[String(localized: "Member No.", bundle: .module),String(localized: "Member Name", bundle: .module),"",String(localized: "Original Currency", bundle: .module),String(localized: "Rate → \(target)", bundle: .module)],numeric:[5])
        for i in 0..<n { settings[6+i,1] = .number(Decimal(i+1),8);settings[6+i,2] = .text(memberLabels[i]) }
        for (i,currency) in currencies.enumerated() {
            settings[6+i,4] = .text(currency); settings[6+i,5] = .number(exchange[currency]!,9)
            if currency != target { settings.validations.append(("E\(6+i)","decimal","0.000000000001")) }
        }
        let inputHeader = 9 + max(n,currencies.count)
        settings.title(inputHeader-1,String(localized: "Item Splits / Payment Ratios", bundle: .module),through:settings.widths.count,style:6)
        settings.header(inputHeader,[String(localized: "Expense / Item", bundle: .module),String(localized: "Rule", bundle: .module),String(localized: "Original Currency", bundle: .module)] + memberLabels,numeric:Set(4..<(4+n)))
        for i in 0..<n { settings[inputHeader,4+i] = .formula(memberRef(i),text:memberLabels[i],style:5) }
        let groupedLines = Dictionary(grouping: lines,by:\.expenseId)
        let groupedConsumers = Dictionary(grouping: consumers,by:\.lineId)
        let groupedPayments = Dictionary(grouping: payments,by:\.expenseId)
        var row = 6;var inputRow = inputHeader+1
        var originalPaid = Array(repeating: [String:Int64](),count:n)
        var originalOwed = originalPaid
        // Original allocations in hidden columns are formula inputs for the same per-currency
        // aggregate conversion used by fetchSettlement; presentation rounding must not change net.
        for expense in expenses {
            try Task.checkCancellation()
            let expenseLines = groupedLines[expense.id] ?? []
            let expensePayments = groupedPayments[expense.id] ?? []
            guard !expenseLines.isEmpty, !expensePayments.isEmpty else { throw LedgerExportError.invalidData }
            let allocations = try SplitAllocator.allocate(lines: expenseLines,consumers: expenseLines.flatMap { groupedConsumers[$0.id] ?? [] })
            let shares = Dictionary(grouping: allocations,by:\.lineId)
            let totalMinor = expenseLines.reduce(Int64(0)) { $0 + $1.amountMinor }
            guard totalMinor > 0, expensePayments.reduce(0,{$0+$1.amountMinor}) == totalMinor else { throw LedgerExportError.invalidData }
            let parent = row
            let childRows = Array((row+1)...(row+expenseLines.count))
            let payInput = inputRow;inputRow += 1
            settings[payInput,1] = .text(expense.merchant);settings[payInput,2] = .text(String(localized: "Payment ratio", bundle: .module));settings[payInput,3] = .text(expense.currency)
            let lineInputs = Dictionary(uniqueKeysWithValues: expenseLines.map { line -> (EntityID,Int) in defer {inputRow+=1};return (line.id,inputRow) })
            let originalFactor = pow(10,Currency.exponent(for:expense.currency))
            func allocateFormula(amount: String, weights: [String], index: Int) -> String {
                let total = sum(weights)
                let bases = weights.map { "ROUNDDOWN(ABS(\(amount))*\(XLSXWorkbook.numeric(originalFactor))*\($0)/(\(total)),0)" }
                let rank = sum(weights.prefix(index+1).map { "IF(\($0)>0,1,0)" })
                let remainder = "ROUND(ABS(\(amount))*\(XLSXWorkbook.numeric(originalFactor)),0)-\(sum(bases))"
                return "IF(\(total)<=0,IF(\(amount)=0,0,NA()),SIGN(\(amount))*(\(bases[index])+IF(AND(\(weights[index])>0,\(rank)<=\(remainder)),1,0))/\(XLSXWorkbook.numeric(originalFactor)))"
            }
            let paymentWeights = (0..<n).map { "'\(settingsName)'!\(col(4+$0))\(payInput)" }
            for i in 0..<n {
                let minor = expensePayments.filter { $0.participantId == members[i].id }.reduce(0,{$0+$1.amountMinor})
                settings[payInput,4+i] = .number(Decimal(minor),8)
                originalPaid[i][expense.currency,default:0] += minor
                detail[parent,paidCol+i] = .formula(allocateFormula(amount:"E\(parent)",weights:paymentWeights,index:i),cached:value(minor,expense.currency))
            }
            settings.validations.append(("D\(payInput):\(col(3+n))\(payInput)","decimal","0"))
            detail[parent,1] = .text(expense.merchant,6);detail[parent,2] = .text(date(expense.occurredAt,zone:expense.timeZone),6)
            detail[parent,4] = .text(expense.currency,6)
            detail[parent,5] = .formula("SUM(E\(childRows.first!):E\(childRows.last!))",cached:value(totalMinor,expense.currency),style:moneyStyle(expense.currency,parent:true))
            detail[parent,6] = .formula(rateRef(expense.currency),cached:exchange[expense.currency]!,style:9)
            detail[parent,7] = .formula(rounded("E\(parent)*F\(parent)",target),cached:converted(totalMinor,expense.currency),style:moneyStyle(target,parent:true))
            detail[parent,8] = .formula((0..<n).map { "IF(\(paymentWeights[$0])>0,\(memberRef($0))&\" \",\"\")" }.joined(separator:"&"),text:expensePayments.compactMap { payment in members.firstIndex { $0.id == payment.participantId }.map { memberLabels[$0] } }.formatted(.list(type: .and)),style:6)
            let receipt = receipts.contains { $0.expenseId == expense.id } ? String(localized: "Has receipt", bundle: .module) : ""
            let original = expense.original.map { String(localized: "Originally paid \($0.plainText) \($0.currency)", bundle: .module) } ?? ""
            detail[parent,noteCol] = .text([receipt,expense.note ?? "",original].filter { !$0.isEmpty }.joined(separator:" · "),6)
            detail[parent,noteCol+1] = .text(expense.id.description);detail[parent,kindCol] = .text(bill)
            detail.heights[parent] = 35
            for (lineIndex,line) in expenseLines.enumerated() {
                let r = childRows[lineIndex];let sr = lineInputs[line.id]!
                let own = shares[line.id] ?? []
                let consumers = groupedConsumers[line.id] ?? []
                let mode = line.splitRule == .weighted ? String(localized: "By share", bundle: .module) : line.splitRule == .exact ? String(localized: "Exact amount", bundle: .module) : String(localized: "By item ratio", bundle: .module)
                settings[sr,1] = .text("\(expense.merchant) / \(line.name)");settings[sr,2] = .text(mode);settings[sr,3] = .text(expense.currency)
                detail[r,1] = .text((lineIndex == expenseLines.count-1 ? "   └ " : "   ├ ")+line.name)
                detail[r,3] = .number(Decimal(line.quantity),8);detail[r,4] = .formula("D\(parent)",text:expense.currency)
                detail[r,5] = .number(value(line.amountMinor,expense.currency),moneyStyle(expense.currency))
                detail[r,6] = .formula("F\(parent)",cached:exchange[expense.currency]!,style:9)
                detail[r,7] = .formula(rounded("E\(r)*F\(r)",target),cached:converted(line.amountMinor,expense.currency),style:moneyStyle(target))
                detail[r,noteCol] = .text(mode,3);detail[r,noteCol+1] = .text(expense.id.description);detail[r,noteCol+2] = .text(line.id.description)
                detail.children.insert(r)
                var weights: [String] = []
                for i in 0..<n {
                    let consumer = consumers.first { $0.participantId == members[i].id }
                    if line.splitRule == .proportional {
                        let itemRows = zip(expenseLines,childRows).filter { $0.0.kind == .item && $0.0.splitRule != .proportional }.map { "\(col(originalCol+i))\($0.1)" }
                        weights.append("MAX(0,\(sum(itemRows)))")
                        settings[sr,4+i] = .text(String(localized: "Follows items", bundle: .module),3)
                    } else {
                        let ref = "'\(settingsName)'!\(col(4+i))\(sr)"
                        weights.append(line.splitRule == .weighted ? "MAX(0,\(ref))" : ref)
                        settings[sr,4+i] = .number(line.splitRule == .exact ? value(consumer?.exactMinor ?? 0,expense.currency) : Decimal(max(0,consumer?.weight ?? 0)),line.splitRule == .exact ? moneyStyle(expense.currency) : 8)
                    }
                }
                if line.splitRule == .weighted { settings.validations.append(("D\(sr):\(col(3+n))\(sr)","decimal","0")) }
                for i in 0..<n {
                    let minor = own.filter { $0.participantId == members[i].id }.reduce(0,{$0+$1.owedMinor})
                    originalOwed[i][expense.currency,default:0] += minor
                    let formula = line.splitRule == .exact ? "IF(ROUND(\(sum(weights))-E\(r),\(Currency.exponent(for:expense.currency)))=0,\(weights[i]),NA())" : allocateFormula(amount:"E\(r)",weights:weights,index:i)
                    detail[r,originalCol+i] = .formula(formula,cached:value(minor,expense.currency))
                    detail[r,9+i] = .formula(rounded("\(col(originalCol+i))\(r)*F\(r)",target),cached:converted(minor,expense.currency),style:moneyStyle(target))
                }
            }
            for i in 0..<n {
                let minor = allocations.filter { $0.participantId == members[i].id }.reduce(0,{$0+$1.owedMinor})
                detail[parent,originalCol+i] = .formula("SUM(\(col(originalCol+i))\(childRows.first!):\(col(originalCol+i))\(childRows.last!))",cached:value(minor,expense.currency))
                detail[parent,9+i] = .formula(rounded("\(col(originalCol+i))\(parent)*F\(parent)",target),cached:converted(minor,expense.currency),style:moneyStyle(target,parent:true))
            }
            row += expenseLines.count+2
        }
        let end = max(6,row-1)
        let totalRow = row+1
        let total = expenses.reduce(Decimal(0)) { partial,expense in partial+converted((groupedLines[expense.id] ?? []).reduce(0,{$0+$1.amountMinor}),expense.currency) }
        detail[totalRow,1] = .text(String(localized: "Total spent / parent rows only", bundle: .module),6)
        detail[totalRow,7] = .formula("SUMIF(\(col(kindCol))6:\(col(kindCol))\(end),\"\(bill)\",G6:G\(end))",cached:total,style:moneyStyle(target,parent:true))
        let repayEnd = 105+transfers.count
        var sent = Array(repeating:[String:Int64](),count:n);var received = sent
        for (index,t) in transfers.enumerated() {
            let r = 6+index
            guard let from = members.firstIndex(where:{$0.id==t.fromParticipantId}),let to = members.firstIndex(where:{$0.id==t.toParticipantId}) else { throw LedgerExportError.invalidData }
            repay[r,1] = .text(date(t.occurredAt));repay[r,2] = .formula(memberRef(from),text:memberLabels[from]);repay[r,3] = .formula(memberRef(to),text:memberLabels[to])
            repay[r,4] = .number(value(t.amountMinor,t.currency),moneyStyle(t.currency));repay[r,5] = .text(t.currency)
            repay[r,6] = .formula("VLOOKUP(E\(r),'\(settingsName)'!$D$6:$E$\(5+currencies.count),2,FALSE)",cached:exchange[t.currency]!,style:9)
            repay[r,7] = .formula(rounded("D\(r)*F\(r)",target),cached:converted(t.amountMinor,t.currency),style:moneyStyle(target))
            repay[r,8] = .text(t.note ?? "");repay[r,9] = .text(t.id.description)
            sent[from][t.currency,default:0] += t.amountMinor;received[to][t.currency,default:0] += t.amountMinor
        }
        for r in (6+transfers.count)...repayEnd {
            repay[r,5] = .formula("IF(D\(r)=\"\",\"\",'\(settingsName)'!D\(6+currencies.firstIndex(of:target)!))",text:"")
            repay[r,6] = .formula("IF(D\(r)=\"\",\"\",VLOOKUP(E\(r),'\(settingsName)'!$D$6:$E$\(5+currencies.count),2,FALSE))",text:"",style:9)
            repay[r,7] = .formula("IF(D\(r)=\"\",\"\",\(rounded("D\(r)*F\(r)",target)))",text:"",style:moneyStyle(target))
        }
        repay.validations = [("B6:C\(repayEnd)","list","Members"),("E6:E\(repayEnd)","list","Currencies"),("D6:D\(repayEnd)","decimal","0")]
        let repaymentTotal = transfers.reduce(Decimal(0)) { $0+converted($1.amountMinor,$1.currency) }
        repay[repayEnd+3,1] = .text(String(localized: "Recorded repayments total", bundle: .module),6);repay[repayEnd+3,7] = .formula("SUM(G6:G\(repayEnd))",cached:repaymentTotal,style:moneyStyle(target,parent:true))
        overview.title(1,String(localized: "MUSUBICHO / Settlement Report", bundle: .module),through:7,style:3);overview.title(3,ledger.name,through:7)
        overview.title(4,[String(localized: "\(expenses.count) expenses", bundle: .module),String(localized: "\(lines.count) line items", bundle: .module),String(localized: "\(n) members", bundle: .module),target].joined(separator: " / "),through:7,style:3)
        overview[6,1] = .text(String(localized: "Total spent / \(target)", bundle: .module),14);overview.merges.append("A6:C6")
        overview[7,1] = .formula("'\(detailName)'!G\(totalRow)",cached:total,style:digits==2 ? 11 : moneyStyle(target));overview.merges.append("A7:C7");overview.heights[7] = 48
        overview[6,5] = .text(String(localized: "Recorded repayments / \(target)", bundle: .module),14);overview.merges.append("E6:G6")
        overview[7,5] = .formula("'\(repayName)'!G\(repayEnd+3)",cached:repaymentTotal,style:moneyStyle(target));overview.merges.append("E7:G7")
        overview.title(10,String(localized: "Member Balances", bundle: .module),through:7,style:6)
        overview.header(11,[String(localized: "Member", bundle: .module),String(localized: "Paid \(target)", bundle: .module),String(localized: "Owes \(target)", bundle: .module),String(localized: "Repaid \(target)", bundle: .module),String(localized: "Received \(target)", bundle: .module),String(localized: "Balance \(target)", bundle: .module),String(localized: "Status", bundle: .module)],numeric:[2,3,4,5,6])
        let toReceive = String(localized: "To receive", bundle: .module)
        let toPay = String(localized: "To pay", bundle: .module)
        let settled = String(localized: "Settled", bundle: .module)
        var nets: [Decimal] = [];var debt: Decimal = 0;var credit: Decimal = 0
        var debts: [Decimal] = [0];var credits: [Decimal] = [0]
        for i in 0..<n {
            let r = 12+i
            overview[r,1] = .formula(memberRef(i),text:memberLabels[i])
            var netParts: [String] = []
            var categories = Array(repeating:[String](),count:4)
            for currency in currencies {
                let code = "'\(settingsName)'!D\(6+currencies.firstIndex(of:currency)!)"
                let paid = "SUMIFS('\(detailName)'!\(col(paidCol+i))6:\(col(paidCol+i))\(end),'\(detailName)'!D6:D\(end),\(code),'\(detailName)'!\(col(kindCol))6:\(col(kindCol))\(end),\"\(bill)\")"
                let owed = "SUMIFS('\(detailName)'!\(col(originalCol+i))6:\(col(originalCol+i))\(end),'\(detailName)'!D6:D\(end),\(code),'\(detailName)'!\(col(kindCol))6:\(col(kindCol))\(end),\"\(bill)\")"
                let outgoing = "SUMIFS('\(repayName)'!D6:D\(repayEnd),'\(repayName)'!B6:B\(repayEnd),A\(r),'\(repayName)'!E6:E\(repayEnd),\(code))"
                let incoming = "SUMIFS('\(repayName)'!D6:D\(repayEnd),'\(repayName)'!C6:C\(repayEnd),A\(r),'\(repayName)'!E6:E\(repayEnd),\(code))"
                for (j,part) in [paid,owed,outgoing,incoming].enumerated() { categories[j].append(rounded("(\(part))*\(rateRef(currency))",target)) }
                netParts.append(rounded("(\(paid)-\(owed)+\(outgoing)-\(incoming))*\(rateRef(currency))",target))
            }
            for (j,amounts) in [originalPaid[i],originalOwed[i],sent[i],received[i]].enumerated() {
                let cached = amounts.reduce(Decimal(0)) { $0+converted($1.value,$1.key) }
                overview[r,j+2] = .formula(sum(categories[j]),cached:cached,style:moneyStyle(target))
            }
            let net = currencies.reduce(Decimal(0)) { $0+converted((originalPaid[i][$1] ?? 0)-(originalOwed[i][$1] ?? 0)+(sent[i][$1] ?? 0)-(received[i][$1] ?? 0),$1) }
            nets.append(net);debt += max(0,-net);credit += max(0,net);debts.append(debt);credits.append(credit)
            overview[r,6] = .formula(sum(netParts),cached:net,style:moneyStyle(target))
            overview[r,7] = .formula("IF(F\(r)>0,\"\(toReceive)\",IF(F\(r)<0,\"\(toPay)\",\"\(settled)\"))",text:net>0 ? toReceive : net<0 ? toPay : settled)
            overview[r,8] = .formula("\(i==0 ? "0" : "H\(r-1)")+MAX(0,-F\(r))",cached:debt)
            overview[r,9] = .formula("\(i==0 ? "0" : "I\(r-1)")+MAX(0,F\(r))",cached:credit)
        }
        overview[13+n,1] = .text(String(localized: "Currency rounding difference", bundle: .module),3);overview[13+n,6] = .formula("SUM(F12:F\(11+n))",cached:nets.reduce(0,+),style:moneyStyle(target))
        overview.title(15+n,String(localized: "Balances are converted after totaling each original currency, the same as the app; amounts converted separately may differ slightly.", bundle: .module),through:7,style:3)
        let suggestion = 18+n
        overview.title(suggestion-1,String(localized: "Suggested Repayments / Not Yet Made", bundle: .module),through:7,style:6)
        overview.header(suggestion,[String(localized: "Payer", bundle: .module),String(localized: "Payee", bundle: .module),String(localized: "Amount \(target)", bundle: .module),String(localized: "Notes", bundle: .module)],numeric:[3])
        var suggestionRow = suggestion+1
        for i in 0..<n { for j in 0..<n where i != j {
            let r = suggestionRow;let from=12+i;let to=12+j
            overview[r,1] = .formula("A\(from)",text:memberLabels[i]);overview[r,2] = .formula("A\(to)",text:memberLabels[j])
            let formula = rounded("MAX(0,MIN(H\(from),I\(to))-MAX(\(i==0 ? "0" : "H\(from-1)"),\(j==0 ? "0" : "I\(to-1)")))",target)
            let amount = max(0,min(debts[i+1],credits[j+1])-max(debts[i],credits[j]))
            overview[r,3] = .formula(formula,cached:amount,style:moneyStyle(target));overview[r,4] = .text(String(localized: "No transfer needed when the amount is —", bundle: .module),3)
            suggestionRow+=1
        } }
        return book
    }
}

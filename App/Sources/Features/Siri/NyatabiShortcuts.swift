import AppIntents

struct NyatabiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogExpenseIntent(), phrases: [
            "Jot down an expense in \(.applicationName)",
            "Log an expense in \(.applicationName)",
            "Add an expense in \(.applicationName)",
            "Help me log an expense in \(.applicationName)",
        ], shortTitle: "Log Expense", systemImageName: "square.and.pencil")
        AppShortcut(intent: TodayPlansIntent(), phrases: [
            "What's on today in \(.applicationName)",
            "Today's plans in \(.applicationName)",
        ], shortTitle: "Today's Plans", systemImageName: "calendar")
        AppShortcut(intent: NextPlanIntent(), phrases: [
            "What's next in \(.applicationName)",
            "Where's next in \(.applicationName)",
            "Where to next in \(.applicationName)",
        ], shortTitle: "Next Up", systemImageName: "mappin.and.ellipse")
        AppShortcut(intent: TodaySpendingIntent(), phrases: [
            "How much did I spend today in \(.applicationName)",
            "Today's spending in \(.applicationName)",
        ], shortTitle: "Today's Spending", systemImageName: "yensign.circle")
        AppShortcut(intent: TodayDistanceIntent(), phrases: [
            "How far did I go today in \(.applicationName)",
            "Today's distance in \(.applicationName)",
        ], shortTitle: "Today's Distance", systemImageName: "figure.walk")
        AppShortcut(intent: WhereIsCompanionIntent(), phrases: [
            "Where's \(\.$companion) in \(.applicationName)",
            "Find \(\.$companion) in \(.applicationName)",
            "Find a companion in \(.applicationName)",
            "Look for a companion in \(.applicationName)",
        ], shortTitle: "Find Companion", systemImageName: "person.crop.circle")
        AppShortcut(intent: AskMeetupIntent(), phrases: [
            "Plan a meetup in \(.applicationName)",
            "Where do we meet in \(.applicationName)",
            "Set up a meetup in \(.applicationName)",
        ], shortTitle: "Ask Where to Meet", systemImageName: "person.3")
        AppShortcut(intent: TellEveryoneIntent(), phrases: [
            "Tell everyone in \(.applicationName)",
            "Message everyone in \(.applicationName)",
            "Let everyone know in \(.applicationName)",
        ], shortTitle: "Tell Everyone", systemImageName: "bubble.left.and.bubble.right")
        AppShortcut(intent: WhereIsEveryoneIntent(), phrases: [
            "Where is everyone in \(.applicationName)",
        ], shortTitle: "Where Is Everyone", systemImageName: "person.2")
    }
}

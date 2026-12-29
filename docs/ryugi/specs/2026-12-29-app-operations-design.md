# Operation registry: 饭团 can do what the user can do

Every operation a user can do in the app is registered once in the app catalog and runs on the data layer; 饭团 calls it with `tools.run(id, args)` — safe ones run at once with undo, risky ones show a confirm card, owner-only ones just open the screen.

- Design: https://artideck.dev/a/nkDJ1ncR9Uepx7HJjdzs2
- Read: `adeck get https://artideck.dev/a/nkDJ1ncR9Uepx7HJjdzs2 --detail` (through the adeck:artifacts launcher)
- Boards: none
- Date: 2026-12-29

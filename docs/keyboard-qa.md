# Keyboard-only QA checklist

Run on macOS with System Settings > Keyboard > "Keyboard navigation" enabled.

## Period / month navigation
- [ ] `⌘[` goes to the previous period, `⌘]` to the next (Time Range menu).
- [ ] `⇧⌘J` jumps back to the current period; `⇧⌘T/W/M/Y` switch granularity.
- [ ] Next-period is disabled (shortcut does nothing) on the latest period.
- [ ] Shortcuts are listed in the Time Range menu.

## Tab order (toolbar)
- [ ] Tab moves: previous chevron -> period label (jump to latest) -> next chevron -> Day/Week/Month/Year; Shift-Tab reverses.
- [ ] Each toolbar button shows the system focus ring while focused (plain-style SwiftUI buttons get it automatically); Space/Return activates it. If a ring is missing, file a bug rather than hand-rolling one.
- [ ] Mouse and trackpad clicks on the same controls still work.

## Sidebar / menus
- [ ] `⌘1`-`⌘7` switch sections, `⌘B` toggles the sidebar.
- [ ] Menu bar popover controls are reachable with Tab.

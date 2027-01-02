import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_state.dart';
import '../../state/menu_pages.dart';
import '../../design/app_theme.dart';
import '../../widgets/panels.dart';

/// Short how-tos for each part of a page, a few lines each.
const pageHowTos = <AppTab, List<String>>{
  AppTab.start: [
    'The app opens here: what needs you, your day and where you left off. Tick, approve or open things straight from the list.',
    'Customise shows, hides and moves its parts, on this device.',
  ],
  AppTab.home: [
    'The first tab of Reports: clients seen this week, who is seeing them, the latest updates and money in.',
    'Pick a week at the top and every card moves to it.',
  ],
  AppTab.dailyReports: [
    'My week, To-do, Team and Insights are the tabs along the top.',
    'Type a task in the add box and press Enter; it goes on Today’s list.',
    'Drag finished work to In review (or use its ⋯ menu) to send it to the person who reviews your work.',
    'Reviewers approve it or return it with a comment. On a phone, swipe a card right to approve, left to return.',
    'Type @ and a name in a comment to tell that person. A task can repeat every week or month.',
  ],
  AppTab.inbox: [
    'Write to one colleague, or start a group: you manage the groups you make. Only the people in a chat can open it, not even an admin.',
    'The + by the message box also shares a task, a record from Tables, a student, news or revenue. Everyone sees only what they may open.',
    'Hold a chat (or right-click it) to pin, mute or archive it. The Tasks filter has the conversations of your tasks.',
  ],
  AppTab.todo: [
    'It is a tab of Tasks. Type and press Enter to add. Star what matters; tick it when done.',
    'Give an item a time for a reminder (switch reminders off in Settings › Your account › Notifications).',
    'Press T on any page to add a to-do without leaving it.',
  ],
  AppTab.week: [
    'Enter new and existing clients for each person and day. Enter moves to the next box; Ctrl Z undoes the last number.',
    'Start a new week with New week (or Ctrl N). Earlier weeks are under Past weeks.',
  ],
  AppTab.revenue: [
    'Add a payment with its amount and purpose. Paste a screenshot or payment message (Ctrl V) and it is read for you.',
    'On an Android phone, share a payment screenshot or M-Pesa message to S&A Hub.',
    'All lists every payment; Insights shows the trends.',
  ],
  AppTab.applications: [
    'Search and filter by status, country or person; save a filter you use often.',
    'Open an application for its details, its timeline and the student’s other applications.',
    'Applications are read from Airtable.',
  ],
  AppTab.students: [
    'Every student you may see, read from Airtable.',
    'Table, Workload (students per contact person) and Check data (likely mistakes) are along the top.',
  ],
  AppTab.tables: [
    'The office’s tables, laid out as in Airtable: tables along the top, then Hide fields, Filter, Group and Sort.',
    'Press a heading to sort, filter, group or hide by it. With a mouse, drag its right edge to change the width.',
    'Save how you set a table up as a view, and come back to it with a tap.',
    'Open a record for all its columns and its history. A table marked View only is still changed in Airtable.',
    'In a table you may change: click a cell, then click again or type. Enter saves and goes down, Tab goes right, Delete empties, Ctrl+Z undoes and Space opens the record. All the keys: the ⋯ menu › Keyboard shortcuts.',
    'Right-click a cell or a record (on a phone or tablet, press and hold) for what can be done with it: copy, clear, call, WhatsApp, duplicate.',
    'Tick records by their number to copy, change or delete several at once.',
    'Managers: Fields (the ⋯ menu) adds, changes, orders and deletes fields and their options, and keeps a field to managers only.',
    'Admins: Who has access (the ⋯ menu) gives a table to people, roles, departments or everyone. For many tables at once: Settings › People › Tables staff can use.',
    'Admins: Make a practice copy (the ⋯ menu) to try changes that reach neither Airtable nor the real table.',
  ],
  AppTab.history: [
    'Every week by month, with each month’s total. Open a week to see or correct it.',
  ],
  AppTab.staff: [
    'In Settings › Staff: who is on the tracker, their order, and each person’s record.',
  ],
  AppTab.reports: [
    'Choose Day, Week, Month, Year or your own dates with Custom.',
    'Hover over a chart (or press and hold on a phone) to see its numbers.',
  ],
  AppTab.aiSummary: [
    'The last tab of Reports: a written summary of each day’s figures.',
    'Admins and managers can ask a question about the totals; answers never name anyone.',
  ],
  AppTab.news: [
    'Study and visa news by country. Save an article, or add it to your to-do or a task.',
  ],
  AppTab.converter: [
    'Converter: drop files here (or choose them): Word to PDF, photos and scans to one PDF, merge or split PDFs, get under a portal’s size limit, passport photo sizes.',
    'Everything in the Converter happens on this device: no file is sent to a website. The original is never changed.',
    'Costs: choose a course, tick what counts for this client, and send them their own copy on WhatsApp. The course itself doesn’t change until you save it.',
    'Templates: press Copy, or press a template to fill it in first. Paste several adds many at once from a document.',
    'Forms: look at a form and send it on WhatsApp. On a computer it’s copied: open the client’s chat and press Ctrl+V.',
    'Currencies: one amount in another currency, and how the rate has moved.',
  ],
  AppTab.appInsights: [
    'For admins: which pages and buttons are used, the ways people take through the app, forms that are opened but not saved, and what goes wrong.',
    'It counts only once you switch it on. It shows roles, never names, and never what anyone typed.',
    'Errors: each problem once, with how many people met it. Mark it as fixed, and you’re told if it comes back in a newer version.',
    'Visits: a visit step by step, to see where people get stuck. Steps are deleted after 30 days.',
    'Devices: what each computer and phone is, how long the app takes to open there, and which are slow.',
    'Security: a check-up of what to put right, unusual activity, and who opened which client or table. “Someone is leaving” shuts an account out everywhere at once.',
    'Every Monday morning you get a summary of the week.',
  ],
  AppTab.settings: [
    'Your account, notifications, text size and theme, the bottom bar on phones, backups and help.',
    'Search Settings with the box at the top.',
  ],
};

/// A tab's own name can say little by itself.
String _howToTitle(AppTab tab) => switch (tab) {
  AppTab.home => 'Reports: Overview',
  AppTab.todo => 'Tasks: To-do',
  AppTab.history => 'Tracker: Past weeks',
  AppTab.aiSummary => 'Reports: AI summary',
  AppTab.staff => 'Settings: Staff',
  _ => tab.label,
};

/// Settings › Help › How-tos: the pages this person can open, a page's tabs
/// together.
class HowTosSection extends ConsumerWidget {
  const HowTosSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabs = [for (final e in ref.watch(menuEntriesProvider)) ...e.views];
    final theme = Theme.of(context);
    final c = context.clarity;
    return AppPanel(
      title: 'How-tos',
      subtitle:
          'A few lines on each page. Press ? on a computer for shortcuts.',
      // The rows' own Material, so opening one shows on the panel.
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              for (final tab in tabs)
                if (pageHowTos[tab] case final lines?)
                  Theme(
                    // No lines above and below an opened page.
                    data: theme.copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      key: ValueKey('help-${tab.name}'),
                      leading: Icon(tab.icon, size: 20, color: c.textSecondary),
                      title: Text(_howToTitle(tab)),
                      childrenPadding: const EdgeInsets.fromLTRB(56, 0, 20, 12),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final line in lines)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 7,
                                    right: 10,
                                  ),
                                  child: MeaningDot(c.accent),
                                ),
                                Expanded(
                                  child: Text(
                                    line,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keywords for Settings' search: every word of every how-to.
String get howToKeywords =>
    'help how to guide ${pageHowTos.values.expand((l) => l).join(' ').toLowerCase()}';

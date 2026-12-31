import 'package:flutter/material.dart';

/// One icon for each meaning, the same on every page. Outlined, except a
/// star that is on.
abstract final class AppIcons {
  static const add = Icons.add;
  static const allPages = Icons.menu;
  static const change = Icons.edit_outlined;
  static const delete = Icons.delete_outline;
  static const close = Icons.close;
  static const chosen = Icons.check;
  static const search = Icons.search;
  static const filter = Icons.filter_list;
  static const sort = Icons.swap_vert;
  static const more = Icons.more_horiz;
  static const opensList = Icons.expand_more;
  static const goesIn = Icons.chevron_right;
  static const back = Icons.arrow_back;
  static const opensElsewhere = Icons.open_in_new;
  static const download = Icons.download_outlined;
  static const upload = Icons.upload_outlined;
  static const attach = Icons.attach_file;
  static const copyLink = Icons.link;
  static const share = Icons.share_outlined;
  static const send = Icons.arrow_upward;
  static const paste = Icons.content_paste;
  static const print = Icons.print_outlined;
  static const refresh = Icons.refresh;
  static const undo = Icons.undo;
  static const star = Icons.star_border;
  static const starred = Icons.star;
  static const notifications = Icons.notifications_none;
  static const date = Icons.calendar_today_outlined;
  static const time = Icons.schedule;
  static const person = Icons.person_outline;
  static const team = Icons.groups_outlined;
  static const student = Icons.person_search_outlined;
  static const application = Icons.school_outlined;
  static const document = Icons.description_outlined;
  static const task = Icons.task_alt;
  static const week = Icons.calendar_view_week_outlined;
  static const table = Icons.table_chart_outlined;
  static const payment = Icons.payments_outlined;
  static const report = Icons.show_chart;
  static const up = Icons.arrow_drop_up;
  static const down = Icons.arrow_drop_down;
  static const template = Icons.article_outlined;
  static const notSent = Icons.cloud_off_outlined;
  static const problem = Icons.error_outline;
  static const information = Icons.info_outline;
  static const locked = Icons.lock_outline;
  static const settings = Icons.settings_outlined;
  static const show = Icons.visibility_outlined;
  static const hide = Icons.visibility_off_outlined;
  static const madeByAi = Icons.auto_awesome_outlined;

  /// Every one with what it means, for the gallery.
  static const all = <(IconData, String)>[
    (add, 'Add, new'),
    (allPages, 'All pages'),
    (change, 'Change'),
    (delete, 'Delete'),
    (close, 'Close, clear'),
    (chosen, 'Chosen, done'),
    (search, 'Search'),
    (filter, 'Filter'),
    (sort, 'Sort'),
    (more, 'More actions'),
    (opensList, 'Opens a list'),
    (goesIn, 'Goes further in'),
    (back, 'Back'),
    (opensElsewhere, 'Opens elsewhere'),
    (download, 'Download'),
    (upload, 'Upload'),
    (attach, 'Attach'),
    (copyLink, 'Copy link'),
    (share, 'Share'),
    (send, 'Send a message'),
    (paste, 'Paste a message'),
    (print, 'Print'),
    (refresh, 'Refresh, retry'),
    (undo, 'Undo'),
    (star, 'Star'),
    (starred, 'Starred'),
    (notifications, 'Notifications'),
    (date, 'Date'),
    (time, 'Time'),
    (person, 'Person'),
    (team, 'Team, department'),
    (student, 'Student'),
    (application, 'Application'),
    (document, 'Document'),
    (task, 'Task'),
    (week, 'Week tracker'),
    (table, 'Table'),
    (payment, 'Payment'),
    (report, 'Report'),
    (up, 'Went up'),
    (down, 'Went down'),
    (template, 'A ready message'),
    (notSent, 'Not sent yet, offline'),
    (problem, 'Problem'),
    (information, 'Information'),
    (locked, 'No access'),
    (settings, 'Settings'),
    (show, 'Show'),
    (hide, 'Hide'),
    (madeByAi, 'Made by AI'),
  ];
}

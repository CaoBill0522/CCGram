// Statistics for the demo: a month of made-up numbers for 每日一图 (a channel
// this account runs) and Flutter 中文交流群 (a group it helps run), in the shape
// Telegram sends them.
import 'dart:convert';
import 'dart:math';

typedef DemoJson = Map<String, dynamic>;

abstract final class DemoStats {
  static const _day = 86400000;

  static DemoJson _value(num value, num previous) => {
    '@type': 'statisticalValue',
    'value': value,
    'previous_value': previous,
    'growth_rate_percentage': previous == 0 ? 0 : (value - previous) / previous * 100,
  };

  /// A chart as Telegram's chart library takes it. [series]: name, colour,
  /// kind ('line', 'step', 'bar', 'area') and the values, one per [x].
  static DemoJson _graph(
    List<int> x,
    List<(String, String, String, List<num>)> series, {
    bool percentage = false,
    bool stacked = false,
    bool yScaled = false,
    String zoom = '',
  }) => {
    '@type': 'statisticalGraphData',
    'json_data': jsonEncode({
      'columns': [
        ['x', ...x],
        for (final (i, s) in series.indexed) ['y$i', ...s.$4],
      ],
      'types': {'x': 'x', for (final (i, s) in series.indexed) 'y$i': s.$3},
      'names': {for (final (i, s) in series.indexed) 'y$i': s.$1},
      'colors': {for (final (i, s) in series.indexed) 'y$i': s.$2},
      if (percentage) 'percentage': true,
      if (stacked) 'stacked': true,
      if (yScaled) 'y_scaled': true,
    }),
    'zoom_token': zoom,
  };

  static List<int> _days(int now, [int count = 30]) {
    final today = DateTime.fromMillisecondsSinceEpoch(now * 1000);
    final start = DateTime(today.year, today.month, today.day).millisecondsSinceEpoch - (count - 1) * _day;
    return [for (var i = 0; i < count; i++) start + i * _day];
  }

  static List<int> _hours(int dayMs, [int count = 24]) => [for (var i = 0; i < count; i++) dayMs + i * 3600000];

  /// Values around [base], wandering by up to [spread], from a seed so the
  /// demo shows the same each time.
  static List<num> _walk(int seed, int count, num base, num spread, {num trend = 0}) {
    final r = Random(seed);
    return [for (var i = 0; i < count; i++) max(0, (base + trend * i + (r.nextDouble() - 0.5) * 2 * spread).round())];
  }

  static List<num> _daily(int seed, int count, num peak) {
    final r = Random(seed);
    return [for (var h = 0; h < count; h++) (peak * (0.25 + 0.75 * pow(sin(pi * ((h + 15) % 24) / 24), 2)) * (0.85 + 0.3 * r.nextDouble())).round()];
  }

  static DemoJson _error([String message = '']) => {'@type': 'statisticalGraphError', 'error_message': message};

  static DemoJson _period(int now) => {'@type': 'dateRange', 'start_date': now - 30 * 86400, 'end_date': now};

  /// 每日一图's statistics; [posts] are ids of its latest posts.
  static DemoJson channel(int now, List<int> posts) {
    final x = _days(now);
    final n = x.length;
    var members = 50300;
    final joined = _walk(1, n, 70, 30), left = _walk(2, n, 40, 20);
    final memberLine = <num>[for (var i = 0; i < n; i++) members += (joined[i] - left[i]).toInt()];
    return {
      '@type': 'chatStatisticsChannel',
      'period': _period(now),
      'member_count': _value(memberLine.last, memberLine.first),
      'mean_message_view_count': _value(18400, 17100),
      'mean_message_share_count': _value(210, 240),
      'mean_message_reaction_count': _value(860, 790),
      'mean_story_view_count': _value(0, 0),
      'mean_story_share_count': _value(0, 0),
      'mean_story_reaction_count': _value(0, 0),
      'enabled_notifications_percentage': 38.6,
      'member_count_graph': _graph(x, [('关注者', '#3497ED', 'line', memberLine)], zoom: 'demo-zoom-members'),
      'join_graph': _graph(x, [('加入', '#4BD964', 'line', joined), ('离开', '#FE3C30', 'line', left)]),
      'mute_graph': _graph(x, [('取消静音', '#3497ED', 'line', _walk(3, n, 25, 10)), ('静音', '#F5A623', 'line', _walk(4, n, 18, 8))]),
      'view_count_by_hour_graph': _graph(_hours(x.last), [('今天', '#3497ED', 'line', _daily(5, 24, 2400)), ('一周前', '#9F6CE6', 'line', _daily(6, 24, 2100))]),
      'view_count_by_source_graph': _graph(x, [
        ('频道', '#3497ED', 'bar', _walk(7, n, 12000, 2500)),
        ('搜索', '#4BD964', 'bar', _walk(8, n, 1800, 600)),
        ('其他频道', '#F5A623', 'bar', _walk(9, n, 2600, 900)),
        ('私聊', '#9F6CE6', 'bar', _walk(10, n, 1200, 400)),
        ('群组', '#39C6D5', 'bar', _walk(11, n, 900, 300)),
      ], stacked: true),
      'join_by_source_graph': _graph(x, [
        ('链接', '#3497ED', 'bar', _walk(12, n, 30, 12)),
        ('搜索', '#4BD964', 'bar', _walk(13, n, 22, 10)),
        ('其他频道', '#F5A623', 'bar', _walk(14, n, 15, 8)),
      ], stacked: true),
      'language_graph': _graph(
        x,
        [
          ('中文', '#3497ED', 'area', _walk(15, n, 3200, 200)),
          ('English', '#4BD964', 'area', _walk(16, n, 900, 120)),
          ('日本語', '#F5A623', 'area', _walk(17, n, 300, 60)),
          ('其他', '#9F6CE6', 'area', _walk(18, n, 200, 50)),
        ],
        percentage: true,
        stacked: true,
      ),
      // Telegram sends some charts later; this one has to be asked for.
      'message_interaction_graph': {'@type': 'statisticalGraphAsync', 'token': 'demo-interactions'},
      'message_reaction_graph': _graph(x, [
        ('❤️', '#FE3C30', 'bar', _walk(19, n, 420, 120)),
        ('👍', '#3497ED', 'bar', _walk(20, n, 300, 90)),
        ('🔥', '#F5A623', 'bar', _walk(21, n, 160, 60)),
      ], stacked: true),
      'story_interaction_graph': _error(),
      'story_reaction_graph': _error(),
      'instant_view_interaction_graph': _error(),
      'recent_interactions': [
        for (final (i, id) in posts.take(3).indexed)
          {
            '@type': 'chatStatisticsInteractionInfo',
            'object_type': {'@type': 'chatStatisticsObjectTypeMessage', 'message_id': id},
            'view_count': 21000 - i * 2600,
            'forward_count': 260 - i * 40,
            'reaction_count': 980 - i * 130,
          },
      ],
    };
  }

  /// Flutter 中文交流群's statistics.
  static DemoJson group(int now) {
    final x = _days(now);
    final n = x.length;
    var members = 2290;
    final joined = _walk(31, n, 9, 5), left = _walk(32, n, 6, 4);
    final memberLine = <num>[for (var i = 0; i < n; i++) members += (joined[i] - left[i]).toInt()];
    final weekdays = [for (var i = 0; i < 7; i++) x[n - 7 + i]];
    return {
      '@type': 'chatStatisticsSupergroup',
      'period': _period(now),
      'member_count': _value(memberLine.last, memberLine.first),
      'message_count': _value(4210, 3980),
      'viewer_count': _value(1730, 1690),
      'sender_count': _value(412, 430),
      'member_count_graph': _graph(x, [('成员', '#3497ED', 'line', memberLine)]),
      'join_graph': _graph(x, [('加入', '#4BD964', 'line', joined), ('离开', '#FE3C30', 'line', left)]),
      'join_by_source_graph': _graph(x, [
        ('链接', '#3497ED', 'bar', _walk(33, n, 5, 3)),
        ('搜索', '#4BD964', 'bar', _walk(34, n, 3, 2)),
        ('被邀请', '#F5A623', 'bar', _walk(35, n, 2, 2)),
      ], stacked: true),
      'language_graph': _graph(
        x,
        [
          ('中文', '#3497ED', 'area', _walk(36, n, 600, 40)),
          ('English', '#4BD964', 'area', _walk(37, n, 80, 20)),
          ('其他', '#9F6CE6', 'area', _walk(38, n, 30, 10)),
        ],
        percentage: true,
        stacked: true,
      ),
      'message_content_graph': _graph(x, [
        ('文字', '#3497ED', 'bar', _walk(39, n, 110, 30)),
        ('照片', '#4BD964', 'bar', _walk(40, n, 18, 8)),
        ('贴纸', '#F5A623', 'bar', _walk(41, n, 12, 6)),
        ('其他', '#9F6CE6', 'bar', _walk(42, n, 6, 4)),
      ], stacked: true),
      'action_graph': _graph(x, [
        ('删除消息', '#FE3C30', 'line', _walk(43, n, 4, 3)),
        ('封禁', '#F5A623', 'line', _walk(44, n, 1, 1)),
        ('限制', '#9F6CE6', 'line', _walk(45, n, 1, 1)),
      ]),
      'day_graph': _graph(_hours(x.last), [('消息', '#3497ED', 'line', _daily(46, 24, 40))]),
      'week_graph': _graph(weekdays, [('消息', '#4BD964', 'bar', _walk(47, 7, 140, 40))]),
      'top_senders': [
        for (final (user, count, chars) in [(3, 412, 38), (4, 365, 52), (2, 190, 24), (6, 88, 31)])
          {'@type': 'chatStatisticsMessageSenderInfo', 'user_id': user, 'sent_message_count': count, 'average_character_count': chars},
      ],
      'top_administrators': [
        {'@type': 'chatStatisticsAdministratorActionsInfo', 'user_id': 1, 'deleted_message_count': 23, 'banned_user_count': 2, 'restricted_user_count': 1},
        {'@type': 'chatStatisticsAdministratorActionsInfo', 'user_id': 3, 'deleted_message_count': 9, 'banned_user_count': 0, 'restricted_user_count': 3},
      ],
      'top_inviters': [
        {'@type': 'chatStatisticsInviterInfo', 'user_id': 2, 'added_member_count': 12},
        {'@type': 'chatStatisticsInviterInfo', 'user_id': 4, 'added_member_count': 5},
      ],
    };
  }

  /// One post's statistics: its first two days, hour by hour.
  static DemoJson message(int now, int postDate) {
    final start = (postDate - postDate % 3600) * 1000;
    final x = _hours(start, 48);
    return {
      '@type': 'messageStatistics',
      'message_interaction_graph': _graph(x, [
        ('浏览', '#3497ED', 'line', [for (var h = 0; h < 48; h++) (4200 * exp(-h / 9) + 60).round()]),
        ('分享', '#4BD964', 'line', [for (var h = 0; h < 48; h++) (52 * exp(-h / 7)).round()]),
      ], yScaled: true),
      'message_reaction_graph': _graph(x, [
        ('❤️', '#FE3C30', 'bar', [for (var h = 0; h < 48; h++) (160 * exp(-h / 6)).round()]),
        ('👍', '#3497ED', 'bar', [for (var h = 0; h < 48; h++) (90 * exp(-h / 6)).round()]),
      ], stacked: true),
    };
  }

  /// What a chart Telegram sent later, or a day zoomed into, turns out to be.
  static DemoJson graph(int now, String token, int x) => switch (token) {
    'demo-interactions' => _graph(_days(now), [
      ('浏览', '#3497ED', 'line', _walk(51, 30, 18000, 3000)),
      ('分享', '#4BD964', 'line', _walk(52, 30, 220, 60)),
    ], yScaled: true),
    'demo-zoom-members' => _graph(_hours(x), [('关注者', '#3497ED', 'line', _walk(53, 24, 51000, 10, trend: 2))]),
    _ => _error('Graph not found'),
  };
}

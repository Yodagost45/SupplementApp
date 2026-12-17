import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

/// Who the profile belongs to, as shown in its header.
class ProfileUser {
  const ProfileUser({this.displayName, this.email, this.photoUrl});

  /// The signed-in Firebase user, or an empty profile when nobody is.
  factory ProfileUser.current() {
    final user = FirebaseAuth.instance.currentUser;
    return ProfileUser(
      displayName: user?.displayName,
      email: user?.email,
      photoUrl: user?.photoURL,
    );
  }

  final String? displayName;
  final String? email;
  final String? photoUrl;

  static String? _nonEmpty(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();

  /// The handle at the top of the page: the part of the email before the @,
  /// else the display name, else a generic word.
  String get username {
    final email = _nonEmpty(this.email);
    if (email != null) return email.split('@').first;
    return _nonEmpty(displayName) ?? 'Profile';
  }

  /// The name under the picture, or null to leave the line out.
  String? get name => _nonEmpty(displayName);
}

/// The three numbers in the profile header. Every user has zeros until
/// these are tracked.
class ProfileStats {
  const ProfileStats({
    this.answersGenerated = 0,
    this.supplementStreak = 0,
    this.karma = 0,
  });

  final int answersGenerated;
  final int supplementStreak;
  final int karma;
}

/// One tab under the profile header.
class ProfileTab {
  const ProfileTab(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// The five tabs, left to right.
const profileTabs = [
  ProfileTab('Quizzes', Icons.checklist),
  ProfileTab('Generated answers', Icons.auto_awesome_outlined),
  ProfileTab('Past searches', Icons.history),
  ProfileTab('Posts and comments', Icons.chat_bubble_outline),
  ProfileTab('Calendar stats', Icons.calendar_month_outlined),
];

/// Picture, stats, name and the two action buttons.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({
    super.key,
    required this.user,
    required this.stats,
    required this.onEditProfile,
    required this.generateResults,
  });

  final ProfileUser user;
  final ProfileStats stats;
  final VoidCallback onEditProfile;

  /// The combined Generate Results button.
  final Widget generateResults;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final name = user.name;
    final photoUrl = user.photoUrl;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.primary, width: 2),
                ),
                child: CircleAvatar(
                  radius: 38,
                  backgroundColor: scheme.primaryContainer,
                  foregroundImage: photoUrl == null
                      ? null
                      : NetworkImage(photoUrl),
                  child: Icon(
                    Icons.person_outline,
                    size: 40,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Stat(
                      value: stats.answersGenerated,
                      label: 'answers\ngenerated',
                    ),
                    _Stat(
                      value: stats.supplementStreak,
                      label: 'supplement\nstreak',
                    ),
                    _Stat(value: stats.karma, label: 'karma'),
                  ],
                ),
              ),
            ],
          ),
          if (name != null) ...[
            const SizedBox(height: 10),
            Text(name, style: text.titleSmall),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onEditProfile,
                  child: const Text('Edit profile'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: generateResults),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$value',
            style: text.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// The icon-only tab row, Instagram style. Labels show as tooltips and are
/// read by screen readers.
class ProfileTabBar extends StatelessWidget implements PreferredSizeWidget {
  const ProfileTabBar({super.key});

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: TabBar(
        indicatorSize: TabBarIndicatorSize.tab,
        indicatorColor: scheme.onSurface,
        labelColor: scheme.onSurface,
        unselectedLabelColor: scheme.outline,
        tabs: [
          for (final tab in profileTabs)
            Tooltip(
              message: tab.label,
              child: Tab(icon: Icon(tab.icon, semanticLabel: tab.label)),
            ),
        ],
      ),
    );
  }
}

/// Pins [ProfileTabBar] while the header scrolls away.
class ProfileTabBarDelegate extends SliverPersistentHeaderDelegate {
  const ProfileTabBarDelegate();

  @override
  double get minExtent => 48;

  @override
  double get maxExtent => 48;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => const ProfileTabBar();

  @override
  bool shouldRebuild(covariant ProfileTabBarDelegate oldDelegate) => false;
}

/// A tab with nothing to list yet.
class ProfileEmptyTab extends StatelessWidget {
  const ProfileEmptyTab({super.key, required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
      child: Column(
        children: [
          Icon(icon, size: 48, color: scheme.outline),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Monthly numbers, a calendar of the current month and a weekly graph.
/// Everything is zero until supplement tracking is built.
class CalendarStatsTab extends StatelessWidget {
  const CalendarStatsTab({super.key, this.today});

  /// Defaults to now. Tests pass a fixed date.
  final DateTime? today;

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final now = today ?? DateTime.now();
    final first = DateTime(now.year, now.month, 1);
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    // Monday first: blanks before the 1st.
    final leading = first.weekday - 1;

    Widget card(Widget child) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );

    Widget tile(String label) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '0',
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              label,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tile('days taken this month'),
                const SizedBox(width: 8),
                tile('current streak'),
                const SizedBox(width: 8),
                tile('longest streak'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_months[now.month - 1]} ${now.year}',
                  style: text.titleSmall,
                ),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 7,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  childAspectRatio: 1.3,
                  children: [
                    for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                      Center(
                        child: Text(
                          d,
                          style: text.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    for (var i = 0; i < leading; i++) const SizedBox.shrink(),
                    for (var day = 1; day <= daysInMonth; day++)
                      Center(
                        child: Container(
                          width: 30,
                          height: 30,
                          alignment: Alignment.center,
                          decoration: day == now.day
                              ? BoxDecoration(
                                  color: scheme.primaryContainer,
                                  shape: BoxShape.circle,
                                )
                              : null,
                          child: Text('$day', style: text.bodySmall),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Doses per week', style: text.titleSmall),
                const SizedBox(height: 12),
                Container(
                  height: 70,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'The graph fills in once supplement tracking is built.',
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

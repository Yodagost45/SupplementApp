import 'package:flutter/material.dart';

import 'auth_screens.dart';
import 'home.dart';

/// One tab of the bottom navigation bar.
class AppSection {
  const AppSection({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.builder,
    this.guestPrompt,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final WidgetBuilder builder;

  /// Non-null when the section needs an account: a guest who taps it is
  /// taken to the create account page, which shows this.
  final String? guestPrompt;

  bool get needsAccount => guestPrompt != null;
}

/// The five sections, left to right.
///
/// Profile holds what used to be the home page. The others are placeholders
/// until they are built.
final List<AppSection> appSections = [
  AppSection(
    label: 'News feed',
    icon: Icons.newspaper_outlined,
    selectedIcon: Icons.newspaper,
    builder: (context) => const PlaceholderSection(title: 'News feed', icon: Icons.newspaper),
  ),
  AppSection(
    label: 'Forum',
    icon: Icons.forum_outlined,
    selectedIcon: Icons.forum,
    builder: (context) => const PlaceholderSection(title: 'Forum', icon: Icons.forum),
  ),
  AppSection(
    label: 'Search',
    icon: Icons.search_outlined,
    selectedIcon: Icons.search,
    builder: (context) => const PlaceholderSection(title: 'Search', icon: Icons.search),
  ),
  AppSection(
    label: 'Calendar',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month,
    builder: (context) =>
        const PlaceholderSection(title: 'Calendar', icon: Icons.calendar_month),
    guestPrompt: 'Want to track your supplements, mood, and more? Create an account!',
  ),
  AppSection(
    label: 'Profile',
    icon: Icons.person_outline,
    selectedIcon: Icons.person,
    builder: (context) => const HomeScreen(),
    guestPrompt:
        'Want personalised supplement suggestions based on a hand-curated dataset? Sign up!',
  ),
];

/// Index of the Profile tab in [appSections].
const profileSectionIndex = 4;

/// Where a guest lands.
const guestSectionIndex = 0;

/// The app: the current section above an Instagram-style bottom bar of icons.
///
/// Guests can open the sections that need no account. Tapping one that does
/// opens the create account page instead, and moves there once they are in.
class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    this.signedIn = true,
    this.initialIndex,
    this.sections,
    this.openSignUp = openSignUpPrompt,
  });

  /// False for a guest.
  final bool signedIn;

  /// Null opens on Profile when signed in, since it is the only section with
  /// content so far, and on the News feed for a guest.
  final int? initialIndex;

  /// Opens the create account page with a prompt; true once signed in.
  final Future<bool> Function(BuildContext context, String prompt) openSignUp;

  /// Defaults to [appSections]. Tests pass their own so the Profile tab
  /// needs no Firebase.
  final List<AppSection>? sections;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late int _index =
      widget.initialIndex ?? (widget.signedIn ? profileSectionIndex : guestSectionIndex);

  /// Built on first visit and then kept, so switching tabs keeps each
  /// section's scroll position and loaded data instead of starting over.
  final Set<int> _visited = {};

  List<AppSection> get _sections => widget.sections ?? appSections;

  @override
  void didUpdateWidget(MainShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signedIn && !widget.signedIn) {
      // Signed out: drop what was built for the old account, and leave any
      // section a guest may not see.
      final sections = _sections;
      _visited.removeWhere((i) => sections[i].needsAccount);
      if (sections[_index].needsAccount) _index = guestSectionIndex;
    }
  }

  Future<void> _select(int i) async {
    final section = _sections[i];
    if (widget.signedIn || !section.needsAccount) {
      setState(() => _index = i);
      return;
    }
    final signedIn = await widget.openSignUp(context, section.guestPrompt!);
    if (signedIn && mounted) setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    _visited.add(_index);
    final sections = _sections;

    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < sections.length; i++)
            _visited.contains(i) ? sections[i].builder(context) : const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        // Icons only, like Instagram. The labels still show as tooltips and
        // are read out by screen readers.
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
        height: 60,
        destinations: [
          for (final section in sections)
            NavigationDestination(
              icon: Icon(section.icon),
              selectedIcon: Icon(section.selectedIcon),
              label: section.label,
              tooltip: section.label,
            ),
        ],
      ),
    );
  }
}

/// An empty section, to be built out later.
class PlaceholderSection extends StatelessWidget {
  const PlaceholderSection({super.key, required this.title, required this.icon});

  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(title), automaticallyImplyLeading: false),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: scheme.outline),
            const SizedBox(height: 12),
            Text('Coming soon', style: TextStyle(color: scheme.outline)),
          ],
        ),
      ),
    );
  }
}

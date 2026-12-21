import 'package:flutter/material.dart';

import 'home.dart';

/// One tab of the bottom navigation bar.
class AppSection {
  const AppSection({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.builder,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final WidgetBuilder builder;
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
  ),
  AppSection(
    label: 'Profile',
    icon: Icons.person_outline,
    selectedIcon: Icons.person,
    builder: (context) => const HomeScreen(),
  ),
];

/// Index of the Profile tab in [appSections].
const profileSectionIndex = 4;

/// The signed-in app: the current section above an Instagram-style bottom
/// bar of icons.
class MainShell extends StatefulWidget {
  const MainShell({super.key, this.initialIndex = profileSectionIndex, this.sections});

  /// Opens on Profile, since it is the only section with content so far.
  final int initialIndex;

  /// Defaults to [appSections]. Tests pass their own so the Profile tab
  /// needs no Firebase.
  final List<AppSection>? sections;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late int _index = widget.initialIndex;

  /// Built on first visit and then kept, so switching tabs keeps each
  /// section's scroll position and loaded data instead of starting over.
  final Set<int> _visited = {};

  List<AppSection> get _sections => widget.sections ?? appSections;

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
        onDestinationSelected: (i) => setState(() => _index = i),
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

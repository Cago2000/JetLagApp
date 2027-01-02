import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/game_models.dart';
import '../services/background_lobby_service.dart';
import '../state/game_controller.dart';
import 'ui_kit.dart';

const String _jetLagChannelUrl = 'https://www.youtube.com/@jetlagthegame';
const String _osmCopyrightUrl = 'https://www.openstreetmap.org/copyright';
const String _githubRepoUrl = 'https://github.com/Cago2000/JetLagApp';
const String _gplLicenseUrl = 'https://www.gnu.org/licenses/gpl-3.0.html';
const String _defaultAppVersionLabel = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: 'v0.0',
);

/// Opens the Credits & License screen.
Future<void> openCreditsPage(
  BuildContext context,
  GameController controller, {
  String versionLabel = _defaultAppVersionLabel,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => CreditsScreen(
        controller: controller,
        versionLabel: versionLabel,
      ),
    ),
  );
}

/// Credits, attribution, and open-source license page.
class CreditsScreen extends StatelessWidget {
  const CreditsScreen({
    super.key,
    required this.controller,
    this.versionLabel = _defaultAppVersionLabel,
  });

  final GameController controller;
  final String versionLabel;

  Future<void> _openUrl(
    BuildContext context, {
    required String url,
    required String label,
  }) async {
    final launched = await BackgroundLobbyService.openExternalUrl(url);
    if (!launched) {
      await Clipboard.setData(ClipboardData(text: url));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$label link copied: $url')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final isJetLag = controller.themeMode == AppThemeMode.jetLag;
        Widget buildScaffold(BuildContext pageCtx) {
          final theme = Theme.of(pageCtx);
          final isDark = theme.brightness == Brightness.dark;
          final mutedColor = isJetLag
              ? JetLagPalette.textMuted
              : theme.colorScheme.onSurfaceVariant;
          final headingStyle = theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: isJetLag ? Colors.white : null,
          );
          final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
            height: 1.4,
            color: isJetLag ? Colors.white.withValues(alpha: 0.9) : null,
          );
          final noteStyle = theme.textTheme.bodySmall?.copyWith(
            height: 1.35,
            color: mutedColor,
          );
          final accentOrange =
              isJetLag ? JetLagPalette.activeOrange : theme.colorScheme.primary;
          final accentCyan =
              isJetLag ? JetLagPalette.railCyan : Colors.teal.shade600;
          final accentGold =
              isJetLag ? JetLagPalette.gold : Colors.amber.shade800;

          return Scaffold(
            appBar: AppBar(
              title: const Text('Credits'),
            ),
            body: TransitGridBackdrop(
              showRadarRings: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                children: [
                  // 1. Featured top credit: Jet Lag: The Game
                  Card(
                    key: const Key('credits_jetlag_card'),
                    color: isJetLag ? jetLagNavyColor : null,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: accentOrange.withValues(
                          alpha: isJetLag ? 0.65 : 0.45,
                        ),
                        width: 1.5,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: accentOrange.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: SizedBox.square(
                                  key: const Key('credits_jetlag_emblem'),
                                  dimension: 28,
                                  child: Image.asset(
                                    'assets/images/jetlag_emblem.png',
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'CREATORS OF THE GAME',
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        letterSpacing: 0.9,
                                        fontWeight: FontWeight.w800,
                                        color: accentOrange,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Jet Lag: The Game',
                                      style: theme.textTheme.titleLarge
                                          ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: isJetLag ? Colors.white : null,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'The biggest credit goes to the original creators of JetLag: The Game (Sam Denby, Ben Doyle, Adam Chase and the whole production team behind it)! I have been a huge fan for many years now and appreciate all the work you do!',
                            style: bodyStyle,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'That being said, this is an unofficial, fan-made app to help others enjoy the great game you created! And if anyone affiliated with the original JetLag: The Game is reading this: I hope you are a fan of this app as well, and if not feel free to contact me <3',
                            style: bodyStyle,
                          ),
                          const SizedBox(height: 12),
                          _CreditLinkChip(
                            key: const Key('credits_jetlag_youtube_link'),
                            leading: const _YouTubeIcon(
                              key: Key('credits_youtube_icon'),
                            ),
                            label: 'Jet Lag: The Game',
                            color: const Color(0xFFFF0000),
                            onTap: () => _openUrl(
                              pageCtx,
                              url: _jetLagChannelUrl,
                              label: 'Jet Lag: The Game',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 2. OpenStreetMap & Open Data Contributors
                  Card(
                    key: const Key('credits_osm_card'),
                    color: isJetLag ? jetLagNavyColor : null,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.public, color: accentCyan),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'OpenStreetMap & Map Data',
                                  style: headingStyle,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Map tiles, transit stations, railway tracks, districts, and landmark data are provided by © OpenStreetMap contributors under the Open Database License (ODbL).',
                            style: bodyStyle,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Additional open data & mapping tools: Nominatim, Overpass API, AWS Open Elevation Tiles (Terrarium), Esri World Imagery (satellite), and flutter_map.',
                            style: noteStyle,
                          ),
                          const SizedBox(height: 12),
                          _CreditLinkChip(
                            icon: Icons.open_in_new,
                            label: 'openstreetmap.org/copyright',
                            color: accentCyan,
                            onTap: () => _openUrl(
                              pageCtx,
                              url: _osmCopyrightUrl,
                              label: 'OpenStreetMap copyright',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 3. Testers
                  Card(
                    key: const Key('credits_testers_card'),
                    color: isJetLag ? jetLagNavyColor : null,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.groups_outlined, color: accentGold),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Testers',
                                  style: headingStyle,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Special thanks to our playtesters for testing games in the field, hunting down bugs, and providing feedback:',
                            style: bodyStyle,
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _TesterChip(
                                name: 'Marlon',
                                color: accentGold,
                                isDark: isDark || isJetLag,
                              ),
                              _TesterChip(
                                name: 'Tim',
                                color: accentGold,
                                isDark: isDark || isJetLag,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 4. Developer, GitHub & GNU GPL-3.0 License
                  Card(
                    key: const Key('credits_developer_card'),
                    color: isJetLag ? jetLagNavyColor : null,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.code, color: accentCyan),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Developer & License',
                                  style: headingStyle,
                                ),
                              ),
                              Text(
                                versionLabel,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: mutedColor,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Developed by Cago2000.',
                            style: bodyStyle?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Copyright (C) 2026 Cago2000.\nLicensed under the GNU General Public License v3.0 (GPL-3.0) so this project and its derivatives remain free and open source.',
                            style: noteStyle,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _CreditLinkChip(
                                key: const Key('credits_github_link'),
                                icon: Icons.code,
                                label: 'github.com/Cago2000/JetLagApp',
                                color: accentCyan,
                                onTap: () => _openUrl(
                                  pageCtx,
                                  url: _githubRepoUrl,
                                  label: 'GitHub',
                                ),
                              ),
                              _CreditLinkChip(
                                key: const Key('credits_gpl_link'),
                                icon: Icons.gavel_outlined,
                                label: 'GNU GPL-3.0',
                                color: accentOrange,
                                onTap: () => _openUrl(
                                  pageCtx,
                                  url: _gplLicenseUrl,
                                  label: 'GNU GPL-3.0 License',
                                ),
                              ),
                              _CreditLinkChip(
                                key: const Key('credits_oss_licenses_btn'),
                                icon: Icons.description_outlined,
                                label: 'Open-Source Packages',
                                color: mutedColor,
                                onTap: () => showLicensePage(
                                  context: pageCtx,
                                  applicationName: 'Jet Lag: Hide & Seek',
                                  applicationVersion: versionLabel,
                                  applicationLegalese:
                                      'Copyright (C) 2026 Cago2000 — GNU GPL-3.0',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return isJetLag
            ? Theme(
                data: jetLagDarkBlueTheme(context),
                child: Builder(builder: buildScaffold),
              )
            : buildScaffold(context);
      },
    );
  }
}

class _CreditLinkChip extends StatelessWidget {
  const _CreditLinkChip({
    super.key,
    this.icon,
    this.leading,
    required this.label,
    required this.color,
    required this.onTap,
  }) : assert(icon != null || leading != null);

  final IconData? icon;
  final Widget? leading;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJetLag = isJetLagHudTheme(theme);
    return Material(
      color: isJetLag
          ? JetLagPalette.navyElevated
          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
      shape: StadiumBorder(
        side: BorderSide(
          color: color.withValues(alpha: isJetLag ? 0.55 : 0.4),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              leading ?? Icon(icon, size: 15, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: isJetLag ? Colors.white : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _YouTubeIcon extends StatelessWidget {
  const _YouTubeIcon({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 14,
      decoration: BoxDecoration(
        color: const Color(0xFFFF0000),
        borderRadius: BorderRadius.circular(4),
      ),
      alignment: Alignment.center,
      child: const Icon(
        Icons.play_arrow,
        size: 12,
        color: Colors.white,
      ),
    );
  }
}

class _TesterChip extends StatelessWidget {
  const _TesterChip({
    required this.name,
    required this.color,
    required this.isDark,
  });

  final String name;
  final Color color;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.2 : 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.5 : 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.person_outline, size: 15, color: color),
          const SizedBox(width: 6),
          Text(
            name,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : null,
                ),
          ),
        ],
      ),
    );
  }
}

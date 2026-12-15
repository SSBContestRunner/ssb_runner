import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange_format.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Read-only "Sending: 59 05" preview under the station fields (D4).
class SettingsStationSentPreview extends ConsumerWidget {
  const new({super.key, required this.definitionId, required this.plan});

  final String definitionId;
  final MyExchangePlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final texts = _texts(ref, l10n);
    final hasExchange = texts.hasExchange;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        // The prototype's primary-tinted "what goes out" card.
        color: Color.alphaBlend(
          scheme.primaryContainer.withValues(alpha: 0.42),
          scheme.surface,
        ),
        border: Border.all(
          color: Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.26),
            scheme.outlineVariant,
          ),
        ),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.stationSentPreviewTitle,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: scheme.onSurfaceVariant, letterSpacing: 0.7),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                texts.value,
                style: AppDataText.style(
                  context,
                  fontSize: 24,
                  color: hasExchange ? scheme.primary : scheme.onSurfaceVariant,
                  metrics: const AppDataTextMetrics(letterSpacing: 1.4),
                ),
              ),
              if (hasExchange) ...[
                const SizedBox(width: 9),
                Text(
                  l10n.stationSentPreviewRstHint,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Text(
            texts.subtitle,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  /// Station values are written straight to storage; subscribing to the
  /// snapshot keeps the preview in step while the operator types.
  ({bool hasExchange, String value, String subtitle}) _texts(
    WidgetRef ref,
    AppLocalizations l10n,
  ) {
    ref.watch(settingsStateProvider);
    final settings = ref.read(appSettingsProvider);
    final exchange = buildMyExchangeText(
      plan: plan,
      context: StationExchangeContext(
        config: settings.stationExchangeConfig(definitionId),
        stationCallsign: ref.read(stationCallsignProvider),
        dxccManager: ref.read(dxccManagerProvider),
      ),
      qsoNumber: 1,
    );
    final fieldLabel = plan.fields.isEmpty
        ? ''
        : l10n.stationFieldLabel(plan.fields.first.id, plan.fields.first.label);
    final hasExchange = exchange.isNotEmpty;
    return (
      hasExchange: hasExchange,
      value: hasExchange ? '59 $exchange' : l10n.stationSentPreviewNotSet,
      subtitle: _subtitle(
        l10n,
        exchange: exchange,
        fieldLabel: fieldLabel,
        hasExchange: hasExchange,
      ),
    );
  }

  String _subtitle(
    AppLocalizations l10n, {
    required String exchange,
    required String fieldLabel,
    required bool hasExchange,
  }) {
    if (!hasExchange) {
      return l10n.stationSentPreviewNotSetHint(fieldLabel);
    }
    if (plan.sendsSerial) {
      return l10n.stationSentPreviewSerialHint;
    }
    return l10n.stationSentPreviewHint(exchange, fieldLabel);
  }
}

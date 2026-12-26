/// The credit the RIPE NCC asks for wherever its routing data is used: its
/// logo, a link, and its own description of the service, word for word.
/// See https://www.ripe.net/ris.
library;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/night_filter.dart';

class RipeCredit extends StatelessWidget {
  const RipeCredit({super.key});

  static final link = Uri.parse('https://www.ripe.net/ris');

  static const description =
      'The RIPE Routing Information Service (RIS) is a RIPE NCC service. With the help of network operators all over '
      'the world, RIS employs a globally distributed set of Remote Route Collectors (RRCs), typically located at '
      'Internet Exchange Points, to collect and store Internet routing data. Volunteers peer with the RRCs using the '
      'BGP protocol and RIS stores the update and withdraw messages. RIS data can be accessed via:\n'
      '- RIPEstat, the “one-stop shop” for all available information about Internet number resources. RIPEstat uses '
      'individual widgets to display routing and other information;\n'
      '- RIS Live, a real time BGP streaming API allowing server-side filtering of BGP messages by prefix or '
      'autonomous system;\n'
      '- RIS Raw Data, available for each route collector, with state dumps and batches of updates made available '
      'periodically;\n'
      '- RISwhois, that searches the latest RIS data for details of an IP address using a plaintext “whois”-style '
      'interface. It is useful when querying RIS data using scripts.';

  static void _open() => launchUrl(link, mode: LaunchMode.externalApplication).ignore();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        link: true,
        label: 'RIPE NCC, opens ripe.net/ris',
        onTap: _open,
        excludeSemantics: true,
        child: Tooltip(
          message: 'ripe.net/ris',
          // The logo is dark blue on white, and isn't ours to recolour. Night
          // vision turns all there is on the screen red, this too.
          child: NightFilter(
            on: isNightVision(context),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _open,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Image.asset('assets/credits/ripe-ncc.png', height: 36, filterQuality: FilterQuality.medium),
                ),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Text('Worked out from RIPE RIS data, ripe.net/ris.', style: _small(context)),
      Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text('What RIPE RIS is', style: _small(context)?.copyWith(fontWeight: FontWeight.w600)),
          children: [Text(description, style: _small(context))],
        ),
      ),
    ],
  );

  static TextStyle? _small(BuildContext context) => Theme.of(context).textTheme.bodySmall;
}

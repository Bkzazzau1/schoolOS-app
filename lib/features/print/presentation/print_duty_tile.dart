import 'package:flutter/material.dart';

import '../../../core/database/local_database.dart';
import '../../../shared/models/school_membership.dart';
import '../../duties/data/my_duties_repository.dart';
import '../data/print_order_choices.dart';
import '../data/print_orders_api.dart';
import 'print_orders_page.dart';

/// The duties the owner gives in Jobs & Delegation that open SkulGen Print orders to someone without the SkulGen
/// Print screen: preparing orders (a principal) and paying for them (the finance officer, or an administrator).
const printOrderDuty = 'printing.order';
const printPayDuty = 'printing.pay';

/// Whether a print duty opens print orders for this person. The school server takes orders prepared by a
/// principal with [printOrderDuty], and payments from the finance officer or an administrator with
/// [printPayDuty] (apps/printing/access.py); the same duty on anyone else opens nothing, so no tile.
bool holdsPrintDuty(Set<String> duties, {required SchoolRole role}) =>
    (role == SchoolRole.principal && duties.contains(printOrderDuty)) ||
    ((role == SchoolRole.accountant || role == SchoolRole.administrator) && duties.contains(printPayDuty));

/// Opens the school's print orders, for someone who reaches them through a duty.
Future<void> openPrintOrders(
  BuildContext context, {
  required SchoolMembership membership,
  required LocalDatabase database,
  required bool canPrepare,
}) {
  final api = PrintOrdersScope.maybeOf(context);
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('SkulGen Print orders')),
      body: PrintOrdersPage(
        membership: membership,
        api: api,
        canPrepare: canPrepare,
        loadChoices: () => loadPrintOrderChoices(database, membership),
      ),
    ),
  ));
}

/// A card that opens SkulGen Print orders, shown only to someone who holds one of the print duties.
class PrintDutyTile extends StatefulWidget {
  const PrintDutyTile({super.key, required this.membership, required this.database});

  final SchoolMembership membership;
  final LocalDatabase database;

  @override
  State<PrintDutyTile> createState() => _PrintDutyTileState();
}

class _PrintDutyTileState extends State<PrintDutyTile> {
  late final Future<Set<String>> _duties =
      MyDutiesRepository(database: widget.database, membership: widget.membership).activeDuties();

  @override
  Widget build(BuildContext context) => FutureBuilder<Set<String>>(
        future: _duties,
        builder: (context, snapshot) {
          final duties = snapshot.data ?? const <String>{};
          if (!holdsPrintDuty(duties, role: widget.membership.role)) return const SizedBox.shrink();
          final prepares = widget.membership.role == SchoolRole.principal && duties.contains(printOrderDuty);
          return Card(
            key: const Key('print-duty-tile'),
            elevation: 0,
            child: ListTile(
              leading: const Icon(Icons.print_outlined),
              title: const Text('SkulGen Print orders', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(prepares
                  ? 'Prepare printed report card orders, the duty the owner gave you.'
                  : 'Pay for approved print orders, the duty the owner gave you.'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openPrintOrders(context, membership: widget.membership, database: widget.database, canPrepare: prepares),
            ),
          );
        },
      );
}

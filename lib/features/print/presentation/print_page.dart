import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../../core/media/media_api.dart';
import '../../../core/media/media_upload_queue.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../../proprietor/data/owner_access_scope.dart';
import '../data/designs_api.dart';
import '../data/print_orders_api.dart';
import '../data/print_repository.dart';
import '../domain/design_format.dart';
import '../domain/report_card_design_pdf.dart';
import 'brand_kit_page.dart';
import 'design_preview.dart';
import 'id_card_design_page.dart';
import 'print_orders_page.dart';
import 'report_card_design_page.dart';
import 'sheet_design_page.dart';

/// SkulGen Print: how the school's documents look. The report card, exam sheet and ID card designs - for the whole school
/// and, where a section wants its own, for that section - and the brand kit they print from. The owner and the administrator
/// change designs; only the owner publishes and changes the brand kit. The Orders tab orders printed report cards
/// from SkulGen and follows them to the school.
class PrintPage extends StatefulWidget {
  const PrintPage({
    super.key,
    required this.membership,
    required this.repository,
    this.api,
    this.ordersApi,
    this.mediaApi,
    this.uploads,
    this.loadPeople,
    this.printer = printPdfBytes,
    this.rasterize = rasterPdfPages,
    this.draw = buildDesignedReportCardPdf,
    this.pickPicture = pickBrandPicture,
  });

  /// Builds the page from what the app tree provides (the school server's Print calls, pictures, the staff list).
  factory PrintPage.of(BuildContext context, {required SchoolMembership membership, required PrintRepository repository}) {
    final access = OwnerAccessScope.maybeOf(context);
    return PrintPage(
      membership: membership,
      repository: repository,
      api: DesignsScope.maybeOf(context),
      ordersApi: PrintOrdersScope.maybeOf(context),
      mediaApi: MediaScope.maybeOf(context),
      uploads: MediaScope.queueOf(context),
      loadPeople: access == null ? null : () => access.loadPeople(membership),
    );
  }

  final SchoolMembership membership;
  final PrintRepository repository;
  final DesignsApi? api;
  final PrintOrdersApi? ordersApi;
  final MediaApi? mediaApi;
  final MediaUploadQueue? uploads;
  final BrandPeopleLoader? loadPeople;
  final PdfPrinter printer;
  final PdfPageRasterizer rasterize;
  final ReportCardPdfDrawer draw;
  final BrandPicturePicker pickPicture;

  @override
  State<PrintPage> createState() => _PrintPageState();
}

class _PrintPageState extends State<PrintPage> {
  PrintSnapshot? _snapshot;
  String? _problem;

  /// The document whose designs the Design tab lists: the report card or an exam sheet.
  String _product = PrintRepository.product;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final snapshot = await widget.repository.load(widget.membership);
      if (mounted) setState(() => _snapshot = snapshot);
    } catch (_) {
      if (mounted) setState(() => _problem = 'SkulGen Print could not be opened on this device.');
    }
  }

  Future<void> _openDesign(String? sectionId) async {
    final snapshot = _snapshot;
    if (snapshot == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _product == idCardProduct
          ? IdCardDesignPage(
              snapshot: snapshot,
              repository: widget.repository,
              sectionId: sectionId,
              api: widget.api,
              printer: widget.printer,
              rasterize: widget.rasterize,
            )
          : _product == PrintRepository.product
          ? ReportCardDesignPage(
              snapshot: snapshot,
              repository: widget.repository,
              sectionId: sectionId,
              api: widget.api,
              printer: widget.printer,
              rasterize: widget.rasterize,
              draw: widget.draw,
              mediaApi: widget.mediaApi,
            )
          : SheetDesignPage(
              snapshot: snapshot,
              repository: widget.repository,
              product: _product,
              sectionId: sectionId,
              api: widget.api,
              printer: widget.printer,
              rasterize: widget.rasterize,
              loadChoices: () => widget.repository.orderChoices(widget.membership),
            ),
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return Center(
        child: _problem == null ? const CircularProgressIndicator() : Text(_problem!, key: const Key('print-problem')),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Column(children: [
        const TabBar(
          key: Key('print-tabs'),
          // Short labels, so all three fit on a small phone without scrolling.
          tabs: [Tab(text: 'Design'), Tab(text: 'Brand kit'), Tab(text: 'Orders')],
        ),
        Expanded(
          child: TabBarView(children: [
            _designs(context, snapshot),
            BrandKitPage(
              key: ValueKey(snapshot),
              snapshot: snapshot,
              repository: widget.repository,
              mediaApi: widget.mediaApi,
              uploads: widget.uploads,
              pickPicture: widget.pickPicture,
              loadPeople: widget.loadPeople,
              onSaved: _load,
            ),
            PrintOrdersPage(
              membership: widget.membership,
              api: widget.ordersApi,
              printer: widget.printer,
              loadChoices: () => widget.repository.orderChoices(widget.membership),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _designs(BuildContext context, PrintSnapshot snapshot) {
    final theme = Theme.of(context);
    final cards = _product == PrintRepository.product;
    final idCards = _product == idCardProduct;
    final things = cards
        ? 'report cards'
        : idCards
        ? 'ID cards'
        : '${(sheetNames[_product] ?? 'sheet').toLowerCase()}s';
    String state(String? sectionId) {
      final published = snapshot.publishedFor(sectionId, _product);
      final draft = snapshot.draft(sectionId, _product);
      final parts = [
        if (published != null) 'Published version ${published.version}',
        if (published == null && sectionId == null && idCards) 'Not published: cards print without a QR code',
        if (published == null && sectionId == null && !idCards)
          'Not published: ${cards ? 'cards' : 'sheets'} print with the classic template',
        if (published == null && sectionId != null) "Uses the school's design",
        if (draft != null) 'draft saved',
      ];
      return parts.join(' · ');
    }

    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
      DropdownButtonFormField<String>(
        key: const Key('print-product'),
        isExpanded: true,
        initialValue: _product,
        decoration: const InputDecoration(labelText: 'Document'),
        items: [
          const DropdownMenuItem(value: PrintRepository.product, child: Text('Report card')),
          for (final product in sheetProducts)
            DropdownMenuItem(value: product, child: Text('${sheetNames[product]} (exam sheet)')),
          const DropdownMenuItem(value: idCardProduct, child: Text('Student ID card')),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _product = value);
        },
      ),
      if (!cards)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(idCards ? idCardDescription : sheetDescriptions[_product] ?? '', style: theme.textTheme.bodySmall),
        ),
      const SizedBox(height: 12),
      Text(
        snapshot.canPublish
            ? 'Choose how $things look. Save a draft, check it, then publish: $things printed after that use it.'
            : snapshot.canEditDesigns
                ? 'Choose how $things look and save a draft. The owner checks and publishes it.'
                : 'How the school prints its $things.',
        style: theme.textTheme.bodyMedium,
      ),
      if (widget.api == null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text("Checking and publishing need your school's server.", style: theme.textTheme.bodySmall),
        ),
      const SizedBox(height: 12),
      Card(
        child: ListTile(
          key: const Key('print-design-school'),
          leading: const Icon(Icons.description_outlined),
          title: const Text('The whole school'),
          subtitle: Text(state(null)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openDesign(null),
        ),
      ),
      if (snapshot.sections.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('A section with its own design', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          "Only if a section's $things should look different. Otherwise it prints with the school's design.",
          style: theme.textTheme.bodySmall,
        ),
        for (final section in snapshot.sections)
          Card(
            child: ListTile(
              key: Key('print-design-${section.id}'),
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(section.name),
              subtitle: Text(state(section.id)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openDesign(section.id),
            ),
          ),
      ],
    ]);
  }
}

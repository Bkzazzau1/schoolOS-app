/// SkulGen Print orders as the school server sends them (schoolOS_backend docs/contracts/print-orders.md). Orders are
/// not synced records: they are read and changed online only, and the server decides every price, state and "may".
library;

Map<String, Object?> _map(Object? value) => value is Map ? Map<String, Object?>.from(value) : const {};

List<Map<String, Object?>> _maps(Object? value) =>
    [if (value is List) for (final item in value.whereType<Map>()) Map<String, Object?>.from(item)];

int _int(Object? value) => value is num ? value.toInt() : 0;

int? _intOrNull(Object? value) => value is num ? value.toInt() : null;

String _text(Object? value) => value == null ? '' : '$value';

DateTime? _when(Object? value) => value is String ? DateTime.tryParse(value)?.toLocal() : null;

/// Kobo as naira with kobo only when there are some, for example 310000 → ₦3,100 and 310050 → ₦3,100.50.
String printMoney(int? minor) {
  if (minor == null) return '-';
  final negative = minor < 0;
  final whole = (minor.abs() ~/ 100).toString();
  final buffer = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buffer.write(',');
    buffer.write(whole[i]);
  }
  final kobo = minor.abs() % 100;
  return '${negative ? '-' : ''}₦$buffer${kobo == 0 ? '' : '.${kobo.toString().padLeft(2, '0')}'}';
}

/// "1 card", "40 cards", "120 booklets": a quantity with the product's unit (`card` when the server sent none).
String printUnits(int quantity, [String unit = '']) {
  final word = unit.isEmpty ? 'card' : unit;
  return '$quantity $word${quantity == 1 ? '' : 's'}';
}

/// One choice a product offers, such as the paper, with its labelled choices and the default.
class PrintProductOption {
  const PrintProductOption({
    required this.key,
    required this.label,
    required this.defaultChoice,
    required this.choices,
    this.setByDesign = false,
  });

  final String key;
  final String label;
  final String defaultChoice;

  /// The server fills this choice in from the design (a booklet's pages): never shown to be picked.
  final bool setByDesign;

  /// Choice code to its label, in the server's order.
  final Map<String, String> choices;
}

/// The kind of product (and of order) that is plastic student ID cards.
const printIdCardKind = 'id_card';

class PrintProduct {
  const PrintProduct({
    required this.code,
    required this.name,
    this.kind = 'report_card',
    required this.unit,
    required this.minimumQuantity,
    required this.options,
  });

  factory PrintProduct.fromJson(Map<String, Object?> json) {
    final options = <PrintProductOption>[];
    _map(json['options']).forEach((key, value) {
      final spec = _map(value);
      options.add(PrintProductOption(
        key: key,
        label: _text(spec['label']).isEmpty ? key : _text(spec['label']),
        defaultChoice: _text(spec['default']),
        choices: {for (final entry in _map(spec['choices']).entries) entry.key: _text(entry.value)},
        setByDesign: spec['setBy'] == 'design',
      ));
    });
    return PrintProduct(
      code: _text(json['code']),
      name: _text(json['name']),
      kind: _text(json['kind']).isEmpty ? 'report_card' : _text(json['kind']),
      unit: _text(json['unit']),
      minimumQuantity: _int(json['minimumQuantity']),
      options: options,
    );
  }

  final String code;
  final String name;

  /// `report_card`, `exam_sheet` (print.md 5: booklets and sheets in the school's own designs) or `id_card`
  /// (plastic student ID cards in the school's ID card design).
  final String kind;
  final String unit;
  final int minimumQuantity;
  final List<PrintProductOption> options;

  bool get isSheet => kind == 'exam_sheet';
  bool get isIdCard => kind == printIdCardKind;

  /// The choices the school picks (not the ones its design sets).
  List<PrintProductOption> get choosable => [for (final option in options) if (!option.setByDesign) option];
}

class PrintPrice {
  const PrintPrice({
    required this.quantity,
    required this.unitPriceMinor,
    required this.setupMinor,
    required this.deliveryMinor,
    required this.rushMinor,
    required this.discountMinor,
    required this.totalMinor,
    required this.depositPercent,
    required this.depositMinor,
    required this.placeholder,
    required this.isFinal,
    this.includedQuantity = 0,
    int? chargedQuantity,
    this.packageName = '',
    this.packageTerm = '',
    this.free = false,
  }) : chargedQuantity = chargedQuantity ?? quantity - includedQuantity;

  static PrintPrice? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = _map(value);
    final package = _map(json['package']);
    final quantity = _int(json['quantity']);
    final included = _int(json['includedQuantity']).clamp(0, quantity);
    return PrintPrice(
      quantity: quantity,
      unitPriceMinor: _int(json['unitPriceMinor']),
      setupMinor: _int(json['setupMinor']),
      deliveryMinor: _int(json['deliveryMinor']),
      rushMinor: _int(json['rushMinor']),
      discountMinor: _int(json['discountMinor']),
      totalMinor: _int(json['totalMinor']),
      depositPercent: _int(json['depositPercent']),
      depositMinor: _int(json['depositMinor']),
      placeholder: json['placeholder'] == true,
      isFinal: json['final'] == true,
      includedQuantity: included,
      chargedQuantity: json['chargedQuantity'] is num ? _int(json['chargedQuantity']) : quantity - included,
      packageName: _text(package['name']),
      packageTerm: '${_text(package['term'])} ${_text(package['session'])}'.trim(),
      free: json['free'] == true,
    );
  }

  final int quantity;
  final int unitPriceMinor;
  final int setupMinor;
  final int deliveryMinor;
  final int rushMinor;
  final int discountMinor;
  final int totalMinor;
  final int depositPercent;
  final int depositMinor;

  /// SkulGen has not set real prices yet: nobody can pay this price.
  final bool placeholder;

  /// The price copied onto the order at approval; before that it is worked out afresh.
  final bool isFinal;

  /// How many of the order the school's SkulGen Print package for the term covers: they are not charged.
  final int includedQuantity;

  /// How many are charged at [unitPriceMinor] each.
  final int chargedQuantity;

  /// The package that covers part of it ("" when the school has none for the term, or it does not include this).
  final String packageName;
  final String packageTerm;

  /// A reprint at SkulGen's cost (the printer's mistake, or damage on the way): nothing to pay, delivery included.
  final bool free;
}

class PrintProblemNote {
  const PrintProblemNote(this.code, this.message);

  final String code;
  final String message;
}

class PrintPupil {
  const PrintPupil({
    required this.studentId,
    required this.name,
    required this.admissionNumber,
    required this.className,
    required this.problems,
    required this.leftOut,
    required this.leftOutReason,
    required this.copyReplaced,
  });

  factory PrintPupil.fromJson(Map<String, Object?> json) => PrintPupil(
        studentId: _text(json['studentId']),
        name: _text(json['name']),
        admissionNumber: _text(json['admissionNumber']),
        className: _text(json['className']),
        problems: [
          for (final item in _maps(json['problems'])) PrintProblemNote(_text(item['code']), _text(item['message'])),
        ],
        leftOut: json['leftOut'] == true,
        leftOutReason: _text(json['leftOutReason']),
        copyReplaced: json['copyReplaced'] == true,
      );

  final String studentId;
  final String name;
  final String admissionNumber;
  final String className;
  final List<PrintProblemNote> problems;
  final bool leftOut;
  final String leftOutReason;

  /// The pupil's card was reopened for correction after approval: the printed copy is no longer the current card.
  final bool copyReplaced;
}

class PrintFileItem {
  const PrintFileItem({
    required this.id,
    required this.className,
    required this.part,
    required this.parts,
    required this.copies,
    required this.pages,
    this.runs = 1,
    this.firstNumber = '',
    this.lastNumber = '',
    this.contents = 'print',
  });

  factory PrintFileItem.fromJson(Map<String, Object?> json) => PrintFileItem(
        id: _text(json['id']),
        className: _text(json['className']),
        part: _int(json['part']),
        parts: _int(json['parts']),
        copies: _int(json['copies']),
        pages: _int(json['pages']),
        runs: json['runs'] is num ? _int(json['runs']) : 1,
        firstNumber: _text(json['firstNumber']),
        lastNumber: _text(json['lastNumber']),
        contents: _text(json['contents']).isEmpty ? 'print' : _text(json['contents']),
      );

  final String id;
  final String className;
  final int part;
  final int parts;
  final int copies;
  final int pages;

  /// How many times the printer prints it: a blank order of sheets is one copy, printed as many times as ordered.
  final int runs;

  /// The booklet numbers in it ("" when it has none).
  final String firstNumber;
  final String lastNumber;

  /// `print`, or `labels`: the labels for the packs of booklets.
  final String contents;

  bool get isLabels => contents == 'labels';

  String get label => parts > 1 ? '$className, part $part of $parts' : className;

  /// What is in it, for the files list: "40 cards · 40 pages", "1 sheet, printed 500 times · 2 pages".
  String detail([String unit = '']) {
    if (isLabels) return '$copies pack label${copies == 1 ? '' : 's'} · $pages page${pages == 1 ? '' : 's'}';
    final what = runs > 1 ? '${printUnits(copies, unit)}, printed $runs times' : printUnits(copies, unit);
    final numbers = firstNumber.isEmpty ? '' : ' · Booklet No. $firstNumber to $lastNumber';
    return '$what · $pages pages$numbers';
  }
}

/// An exam sheet order's choices (print.md 5), and its booklet numbers once the files are made.
class PrintSheetOrder {
  const PrintSheetOrder({
    required this.kind,
    this.section = '',
    this.subject = '',
    this.perSubject = false,
    this.copies = 1,
    this.firstNumber = '',
    this.lastNumber = '',
  });

  static PrintSheetOrder? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = _map(value);
    return PrintSheetOrder(
      kind: _text(json['kind']),
      section: _text(json['section']),
      subject: _text(json['subject']),
      perSubject: json['perSubject'] == true,
      copies: json['copies'] is num ? _int(json['copies']) : 1,
      firstNumber: _text(json['firstNumber']),
      lastNumber: _text(json['lastNumber']),
    );
  }

  /// `blank`, `extra` or `named`.
  final String kind;
  final String section;
  final String subject;
  final bool perSubject;
  final int copies;
  final String firstNumber;
  final String lastNumber;

  bool get isNamed => kind == 'named';

  /// "Blank", "Extra sheets", "Named, one set for each subject" and so on, for the order's page.
  String get summary {
    final parts = <String>[
      switch (kind) {
        'named' => perSubject ? 'Named, one set for each subject' : 'Named',
        'extra' => 'Extra sheets',
        _ => 'Blank',
      },
      if (isNamed && copies > 1) '$copies sets each',
      if (subject.isNotEmpty) subject,
      if (!isNamed) section.isEmpty ? "the school's design" : "$section's design",
      if (firstNumber.isNotEmpty) 'Booklet No. $firstNumber to $lastNumber',
    ];
    return parts.join(' · ');
  }
}

/// How many exam sheets to order for some classes: pupils × subjects × sheets each, plus a spare.
class SheetSuggestion {
  const SheetSuggestion({
    required this.classes,
    required this.pupils,
    required this.sheetsEach,
    required this.sparePercent,
    required this.spare,
    required this.quantity,
    required this.placeholder,
  });

  factory SheetSuggestion.fromJson(Map<String, Object?> json) => SheetSuggestion(
        classes: [
          for (final item in _maps(json['classes']))
            (name: _text(item['name']), pupils: _int(item['pupils']), subjects: _int(item['subjects'])),
        ],
        pupils: _int(json['pupils']),
        sheetsEach: _int(json['sheetsEach']),
        sparePercent: _int(json['sparePercent']),
        spare: _int(json['spare']),
        quantity: _int(json['quantity']),
        placeholder: json['placeholder'] == true,
      );

  final List<({String name, int pupils, int subjects})> classes;
  final int pupils;
  final int sheetsEach;
  final int sparePercent;
  final int spare;
  final int quantity;

  /// The spare percentage is not SkulGen's final figure yet.
  final bool placeholder;

  /// "JSS 1A: 40 pupils × 9 subjects" lines and the sum, in words.
  String get explanation => [
        for (final c in classes) '${c.name}: ${c.pupils} pupils × ${c.subjects < 1 ? 1 : c.subjects} subjects',
        '× $sheetsEach each, plus $sparePercent% spare ($spare) = $quantity'
            "${placeholder ? " (the spare is not SkulGen's final figure yet)" : ''}",
      ].join('\n');
}

class PrintPaymentItem {
  const PrintPaymentItem({
    required this.id,
    required this.reference,
    required this.method,
    required this.part,
    required this.status,
    required this.statusLabel,
    required this.amountMinor,
    required this.checkoutUrl,
    required this.problem,
    required this.by,
    required this.createdAt,
    required this.paidAt,
  });

  factory PrintPaymentItem.fromJson(Map<String, Object?> json) => PrintPaymentItem(
        id: _text(json['id']),
        reference: _text(json['reference']),
        method: _text(json['method']),
        part: _text(json['part']),
        status: _text(json['status']),
        statusLabel: _text(json['statusLabel']),
        amountMinor: _int(json['amountMinor']),
        checkoutUrl: _text(json['checkoutUrl']),
        problem: _text(json['problem']),
        by: _text(json['by']),
        createdAt: _when(json['createdAt']),
        paidAt: _when(json['paidAt']),
      );

  final String id;
  final String reference;
  final String method;
  final String part;
  final String status;
  final String statusLabel;
  final int amountMinor;

  /// SkulGen's Paystack checkout, while it is still open.
  final String checkoutUrl;
  final String problem;
  final String by;
  final DateTime? createdAt;
  final DateTime? paidAt;

  bool get isOpenCheckout => method == 'paystack' && status == 'pending' && checkoutUrl.isNotEmpty;
}

class PrintTransferAccount {
  const PrintTransferAccount({required this.bank, required this.accountName, required this.accountNumber, required this.narration});

  final String bank;
  final String accountName;
  final String accountNumber;

  /// What to write on the transfer: the order's reference.
  final String narration;
}

class PrintPaymentInfo {
  const PrintPaymentInfo({
    required this.paidMinor,
    required this.depositDueMinor,
    required this.balanceMinor,
    required this.depositWaived,
    required this.balanceWaived,
    required this.online,
    required this.transfer,
    required this.blocked,
    required this.blockedMessage,
    required this.items,
  });

  factory PrintPaymentInfo.fromJson(Map<String, Object?> json) {
    final transfer = json['transfer'] is Map ? _map(json['transfer']) : null;
    return PrintPaymentInfo(
      paidMinor: _int(json['paidMinor']),
      depositDueMinor: _int(json['depositDueMinor']),
      balanceMinor: _int(json['balanceMinor']),
      depositWaived: json['depositWaived'] == true,
      balanceWaived: json['balanceWaived'] == true,
      online: json['online'] == true,
      transfer: transfer == null
          ? null
          : PrintTransferAccount(
              bank: _text(transfer['bank']),
              accountName: _text(transfer['accountName']),
              accountNumber: _text(transfer['accountNumber']),
              narration: _text(transfer['narration']),
            ),
      blocked: _text(json['blocked']),
      blockedMessage: _text(json['blockedMessage']),
      items: [for (final item in _maps(json['items'])) PrintPaymentItem.fromJson(item)],
    );
  }

  final int paidMinor;
  final int depositDueMinor;
  final int balanceMinor;
  final bool depositWaived;
  final bool balanceWaived;
  final bool online;
  final PrintTransferAccount? transfer;

  /// Why the order cannot be paid now (`not_payable`, `placeholder_price`, `paid`, `awaiting_check`...), or ''.
  final String blocked;
  final String blockedMessage;
  final List<PrintPaymentItem> items;

  PrintPaymentItem? get openCheckout => items.where((item) => item.isOpenCheckout).firstOrNull;
}

class PrintDelivery {
  const PrintDelivery({
    required this.dueOn,
    required this.dispatchedAt,
    required this.carrier,
    required this.tracking,
    required this.note,
    required this.deliveredAt,
  });

  static PrintDelivery? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = _map(value);
    return PrintDelivery(
      dueOn: DateTime.tryParse(_text(json['dueOn'])),
      dispatchedAt: _when(json['dispatchedAt']),
      carrier: _text(json['carrier']),
      tracking: _text(json['tracking']),
      note: _text(json['note']),
      deliveredAt: _when(json['deliveredAt']),
    );
  }

  /// The day it must go out by.
  final DateTime? dueOn;
  final DateTime? dispatchedAt;
  final String carrier;
  final String tracking;
  final String note;
  final DateTime? deliveredAt;
}

/// What can go wrong with what came, as the server names it.
const printProblemKinds = <String, String>{
  'missing': 'Some are missing',
  'damaged': 'Damaged',
  'wrong': 'Wrong cards or wrong printing',
  'late': 'Not delivered',
  'other': 'Something else',
};

class PrintProblem {
  const PrintProblem({
    required this.kind,
    required this.kindLabel,
    required this.description,
    required this.isOpen,
    required this.outcomeLabel,
    required this.resolution,
    required this.raisedBy,
    required this.raisedAt,
    required this.resolvedAt,
    this.hasPhoto = false,
  });

  static PrintProblem? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = _map(value);
    return PrintProblem(
      kind: _text(json['kind']),
      kindLabel: _text(json['kindLabel']),
      description: _text(json['description']),
      isOpen: json['status'] == 'open',
      outcomeLabel: _text(json['outcomeLabel']),
      resolution: _text(json['resolution']),
      raisedBy: _text(json['raisedBy']),
      raisedAt: _when(json['raisedAt']),
      resolvedAt: _when(json['resolvedAt']),
      hasPhoto: json['hasPhoto'] == true,
    );
  }

  final String kind;
  final String kindLabel;
  final String description;
  final bool isOpen;
  final String outcomeLabel;

  /// What SkulGen did about it.
  final String resolution;
  final String raisedBy;
  final DateTime? raisedAt;
  final DateTime? resolvedAt;

  /// A photo of what was wrong went with it (only SkulGen staff open it).
  final bool hasPhoto;
}

/// When the order should arrive, and SkulGen's order deadline for its term (print.md 6 "Deadlines"). An order
/// approved after the deadline is not refused: the school is told it may arrive after the term ends.
class PrintTiming {
  const PrintTiming({
    this.arrivesAbout,
    this.termEndsOn,
    this.orderBy,
    this.afterDeadline = false,
    this.mayArriveAfterTermEnds = false,
  });

  static PrintTiming? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = _map(value);
    DateTime? day(Object? raw) => raw is String ? DateTime.tryParse(raw) : null;
    return PrintTiming(
      arrivesAbout: day(json['arrivesAbout']),
      termEndsOn: day(json['termEndsOn']),
      orderBy: day(json['orderBy']),
      afterDeadline: json['afterDeadline'] == true,
      mayArriveAfterTermEnds: json['mayArriveAfterTermEnds'] == true,
    );
  }

  /// The day it should arrive, or null when SkulGen cannot say (no printer free, held, or already arrived).
  final DateTime? arrivesAbout;
  final DateTime? termEndsOn;

  /// The last day to approve it to be sure of it before the term ends; null with no term.
  final DateTime? orderBy;
  final bool afterDeadline;
  final bool mayArriveAfterTermEnds;

  bool get isEmpty => arrivesAbout == null && orderBy == null;
}

class PrintEvent {
  const PrintEvent({required this.action, required this.by, required this.at, required this.reason});

  factory PrintEvent.fromJson(Map<String, Object?> json) =>
      PrintEvent(action: _text(json['action']), by: _text(json['by']), at: _when(json['at']), reason: _text(json['reason']));

  final String action;
  final String by;
  final DateTime? at;
  final String reason;

  static const _labels = {
    'created': 'Order started',
    'changed': 'Changed',
    'checked': 'Checked again',
    'left_out': 'Pupil left out',
    'included': 'Pupil put back',
    'submitted': 'Sent for approval',
    'returned': 'Back to draft',
    'files_made': 'Files made',
    'files_failed': 'Files could not be made',
    'approved': 'Approved',
    'approval_withdrawn': 'Approval taken back',
    'payment_started': 'Payment started',
    'transfer_sent': 'Transfer sent',
    'paid': 'Paid',
    'transfer_accepted': 'Transfer accepted',
    'transfer_refused': 'Transfer refused',
    'payment_mismatch': 'Payment did not match',
    'confirmed': 'Confirmed',
    'deposit_waived': 'Deposit let go',
    'balance_waived': 'Balance let go',
    'assigned': 'Sent to be printed',
    'printer_accepted': 'Printing accepted',
    'printer_declined': 'Printing rearranged',
    'printer_withdrawn': 'Printing rearranged',
    'printing_started': 'Printing started',
    'quality_checked': 'Checked after printing',
    'dispatched': 'Sent out',
    'delivered': 'Delivered',
    'problem_reported': 'Problem reported',
    'problem_resolved': 'Problem answered',
    'held': 'Put on hold',
    'released': 'Hold lifted',
    'cancelled': 'Cancelled',
    'closed': 'Closed',
    'money_to_return': 'Money to be returned',
    'paid_after_cancel': 'Paid after it was cancelled',
    'overpaid': 'Paid more than the total',
    'reprint_made': 'Reprint made',
  };

  String get label => _labels[action] ?? (action.isEmpty ? 'Changed' : '${action[0].toUpperCase()}${action.substring(1).replaceAll('_', ' ')}');
}

/// What the person may do now, as the server says: the app shows only these buttons, and the server checks again.
class PrintOrderMay {
  const PrintOrderMay({
    this.change = false,
    this.submit = false,
    this.returnToDraft = false,
    this.approve = false,
    this.withdrawApproval = false,
    this.pay = false,
    this.confirmDelivery = false,
    this.reportProblem = false,
    this.cancel = false,
    this.reprint = false,
    bool? pupils,
  }) : pupils = pupils ?? change;

  factory PrintOrderMay.fromJson(Map<String, Object?> json) => PrintOrderMay(
        change: json['change'] == true,
        submit: json['submit'] == true,
        returnToDraft: json['returnToDraft'] == true,
        approve: json['approve'] == true,
        withdrawApproval: json['withdrawApproval'] == true,
        pay: json['pay'] == true,
        confirmDelivery: json['confirmDelivery'] == true,
        reportProblem: json['reportProblem'] == true,
        cancel: json['cancel'] == true,
        reprint: json['reprint'] == true,
        // An older server has no "pupils": there, changing a draft is what allows it.
        pupils: json.containsKey('pupils') ? json['pupils'] == true : json['change'] == true,
      );

  final bool change;
  final bool submit;
  final bool returnToDraft;
  final bool approve;
  final bool withdrawApproval;
  final bool pay;
  final bool confirmDelivery;
  final bool reportProblem;
  final bool cancel;

  /// Order a reprint of the school's own mistake (the order has arrived).
  final bool reprint;

  /// Check the pupils again, leave one out or put one back: a reprint too, which cannot otherwise be changed.
  final bool pupils;
}

/// What a reprint reprints, and why. A reprint of the printer's mistake or of damage on the way is free.
class PrintReprintInfo {
  const PrintReprintInfo({
    required this.ofId,
    required this.ofReference,
    required this.reason,
    required this.reasonLabel,
    required this.free,
  });

  static PrintReprintInfo? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = _map(value);
    final of = _map(json['of']);
    return PrintReprintInfo(
      ofId: _text(of['id']),
      ofReference: _text(of['reference']),
      reason: _text(json['reason']),
      reasonLabel: _text(json['reasonLabel']),
      free: json['free'] == true,
    );
  }

  final String ofId;
  final String ofReference;

  /// `printer_error`, `school_error` or `delivery_damage`.
  final String reason;
  final String reasonLabel;
  final bool free;
}

/// A reprint made of an order.
class PrintReprintRef {
  const PrintReprintRef({
    required this.id,
    required this.reference,
    required this.state,
    required this.stateLabel,
    required this.free,
  });

  factory PrintReprintRef.fromJson(Map<String, Object?> json) => PrintReprintRef(
    id: _text(json['id']),
    reference: _text(json['reference']),
    state: _text(json['state']),
    stateLabel: _text(json['stateLabel']),
    free: json['free'] == true,
  );

  final String id;
  final String reference;
  final String state;
  final String stateLabel;
  final bool free;
}

class PrintClassRef {
  const PrintClassRef(this.id, this.name);

  final String id;
  final String name;
}

/// An order in the list (a summary) or in full (from the order's own page). Fields a summary lacks are empty.
class PrintOrder {
  const PrintOrder({
    required this.id,
    required this.reference,
    required this.state,
    required this.stateLabel,
    required this.product,
    required this.productName,
    this.kind = '',
    required this.termId,
    required this.termName,
    required this.sessionName,
    required this.classes,
    required this.quantity,
    required this.rush,
    required this.totalMinor,
    required this.paidMinor,
    required this.balanceMinor,
    required this.createdAt,
    required this.approvedAt,
    this.options = const {},
    this.note = '',
    this.unit = '',
    this.sheet,
    this.price,
    this.payment,
    this.delivery,
    this.problem,
    this.timing,
    this.pupils = const [],
    this.problemCount = 0,
    this.leftOutCount = 0,
    this.filesStatus = '',
    this.filesError = '',
    this.files = const [],
    this.events = const [],
    this.createdBy = '',
    this.approvedBy = '',
    this.may = const PrintOrderMay(),
    this.seesContents = false,
    this.startedPayment,
    this.isReprint = false,
    this.reprint,
    this.reprints = const [],
  });

  factory PrintOrder.fromJson(Map<String, Object?> json) {
    final term = _map(json['term']);
    final check = json['check'] is Map ? _map(json['check']) : null;
    final files = json['files'] is Map ? _map(json['files']) : null;
    return PrintOrder(
      id: _text(json['id']),
      reference: _text(json['reference']),
      state: _text(json['state']),
      stateLabel: _text(json['stateLabel']),
      product: _text(json['product']),
      productName: _text(json['productName']),
      kind: _text(json['kind']),
      termId: _text(term['id']),
      termName: _text(term['name']),
      sessionName: _text(term['session']),
      classes: [for (final item in _maps(json['classes'])) PrintClassRef(_text(item['id']), _text(item['name']))],
      quantity: _int(json['quantity']),
      rush: json['rush'] == true,
      totalMinor: _intOrNull(json['totalMinor']) ?? PrintPrice.fromJson(json['price'])?.totalMinor,
      paidMinor: _int(json['paidMinor']),
      balanceMinor: _int(json['balanceMinor']),
      createdAt: _when(json['createdAt']),
      approvedAt: _when(json['approvedAt']),
      options: {for (final entry in _map(json['options']).entries) entry.key: _text(entry.value)},
      note: _text(json['note']),
      unit: _text(json['unit']),
      sheet: PrintSheetOrder.fromJson(json['sheet']),
      price: PrintPrice.fromJson(json['price']),
      payment: json['payment'] is Map ? PrintPaymentInfo.fromJson(_map(json['payment'])) : null,
      delivery: PrintDelivery.fromJson(json['delivery']),
      problem: PrintProblem.fromJson(json['problem']),
      timing: PrintTiming.fromJson(json['timing']),
      pupils: [if (check != null) for (final item in _maps(check['pupils'])) PrintPupil.fromJson(item)],
      problemCount: check == null ? 0 : _int(check['problems']),
      leftOutCount: check == null ? 0 : _int(check['leftOut']),
      filesStatus: files == null ? '' : _text(files['status']),
      filesError: files == null ? '' : _text(files['error']),
      files: [if (files != null) for (final item in _maps(files['items'])) PrintFileItem.fromJson(item)],
      events: [for (final item in _maps(json['events'])) PrintEvent.fromJson(item)],
      createdBy: _text(json['createdBy']),
      approvedBy: _text(json['approvedBy']),
      may: PrintOrderMay.fromJson(_map(json['may'])),
      seesContents: check != null,
      startedPayment: json['startedPayment'] is Map ? PrintPaymentItem.fromJson(_map(json['startedPayment'])) : null,
      isReprint: json['isReprint'] == true || json['reprint'] is Map,
      reprint: PrintReprintInfo.fromJson(json['reprint']),
      reprints: [for (final item in _maps(json['reprints'])) PrintReprintRef.fromJson(item)],
    );
  }

  final String id;
  final String reference;
  final String state;
  final String stateLabel;
  final String product;
  final String productName;

  /// The product's kind (`report_card`, `exam_sheet`, `id_card`); empty from an older server.
  final String kind;
  final String termId;
  final String termName;
  final String sessionName;
  final List<PrintClassRef> classes;
  final int quantity;
  final bool rush;
  final int? totalMinor;
  final int paidMinor;
  final int balanceMinor;
  final DateTime? createdAt;
  final DateTime? approvedAt;
  final Map<String, String> options;
  final String note;

  /// What one is called ("card", "booklet", "sheet").
  final String unit;

  /// An exam sheet order's choices; null for report cards.
  final PrintSheetOrder? sheet;
  final PrintPrice? price;
  final PrintPaymentInfo? payment;
  final PrintDelivery? delivery;
  final PrintProblem? problem;

  /// When it should arrive and the term's deadline; null from a server without them.
  final PrintTiming? timing;
  final List<PrintPupil> pupils;
  final int problemCount;
  final int leftOutCount;

  /// `none`, `making`, `ready` or `failed`.
  final String filesStatus;
  final String filesError;
  final List<PrintFileItem> files;
  final List<PrintEvent> events;
  final String createdBy;
  final String approvedBy;
  final PrintOrderMay may;

  /// Whether this person sees the pupils, the files and the history (not someone who only pays).
  final bool seesContents;

  /// The payment a `pay` call just started.
  final PrintPaymentItem? startedPayment;

  /// A reprint of another order (the list says so; the order's own page says of which, in [reprint]).
  final bool isReprint;
  final PrintReprintInfo? reprint;

  /// The reprints made of this order.
  final List<PrintReprintRef> reprints;

  String get classNames => classes.map((c) => c.name).join(', ');

  /// "40 cards", "120 booklets".
  String get units => printUnits(quantity, unit);

  bool get isSheets => sheet != null;

  /// Blank and extra exam sheets are reprinted by number; report cards, ID cards and named sheets by pupil.
  bool get reprintsByNumber => sheet != null && !sheet!.isNamed;

  /// Plastic ID cards: each pupil's card has its own QR code, valid once the school says the cards arrived.
  bool get isIdCards => kind == printIdCardKind;

  bool get isDraft => state == 'draft';

  bool get isFinished => state == 'closed' || state == 'cancelled';

  bool get filesMaking => filesStatus == 'making';
}

import '../../bankconnect/domain/json_read.dart';
import 'family_fees_models.dart';

/// Parents ordering from the school store in the app.
///
/// PAY FIRST, THEN COLLECT: placing an order charges the family's STORE account at once (never its school-fees
/// account), and the Finance Office hands the items over only once it is paid. The ordered items are HELD: the
/// server takes them off the stock when the order is placed and puts them back if it is cancelled. Everything here
/// is what the server says; the app never prices an order or decides its state itself.

/// Something a parent can order. [price] is whole naira; [available] is what is still free to order.
class ShopItem {
  const ShopItem({required this.id, required this.name, required this.price, required this.available});

  factory ShopItem.fromJson(Map<String, dynamic> json) => ShopItem(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        price: (json['price'] as num?)?.toInt() ?? 0,
        available: (json['available'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String name;
  final int price;
  final int available;

  bool get soldOut => available <= 0;
}

/// One of the parent's own children, whom an order can be for. [studentId] is the school's student code.
class ShopChild {
  const ShopChild({required this.studentId, required this.name, required this.className});

  factory ShopChild.fromJson(Map<String, dynamic> json) => ShopChild(
        studentId: json['studentId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        className: json['className'] as String? ?? '',
      );

  final String studentId;
  final String name;
  final String className;
}

class StoreOrderLine {
  const StoreOrderLine({required this.itemId, required this.itemName, required this.quantity, required this.unitPrice});

  factory StoreOrderLine.fromJson(Map<String, dynamic> json) => StoreOrderLine(
        itemId: json['itemId'] as String? ?? '',
        itemName: json['itemName'] as String? ?? '',
        quantity: (json['quantity'] as num?)?.toInt() ?? 0,
        unitPrice: (json['unitPrice'] as num?)?.toInt() ?? 0,
      );

  final String itemId;
  final String itemName;
  final int quantity;

  /// Whole naira, as the store priced it when the order was placed.
  final int unitPrice;

  String get label => '$quantity x $itemName';
}

/// An order, for the parent or the Finance Office. [state] is one of awaiting_payment, ready, collected, returned or
/// cancelled; [stateLabel] is the server's words for it.
class StoreOrderInfo {
  const StoreOrderInfo({
    required this.id,
    required this.number,
    required this.state,
    required this.stateLabel,
    required this.studentId,
    required this.studentName,
    required this.familyId,
    required this.familyName,
    required this.lines,
    required this.amountMinor,
    required this.paidMinor,
    required this.outstandingMinor,
    required this.placedAt,
    required this.canCancel,
    this.note = '',
    this.receiptNumber = '',
    this.cancelReason = '',
    this.chargeId = '',
    this.canHandOver = false,
    this.payBy,
  });

  factory StoreOrderInfo.fromJson(Map<String, dynamic> json) => StoreOrderInfo(
        id: json['id'] as String? ?? '',
        number: json['number'] as String? ?? '',
        state: json['state'] as String? ?? '',
        stateLabel: json['stateLabel'] as String? ?? '',
        studentId: json['studentId'] as String? ?? '',
        studentName: json['studentName'] as String? ?? '',
        familyId: json['familyId'] as String? ?? '',
        familyName: json['familyName'] as String? ?? '',
        lines: [for (final l in readMaps(json['lines'])) StoreOrderLine.fromJson(l)],
        amountMinor: (json['amountMinor'] as num?)?.toInt() ?? 0,
        paidMinor: (json['paidMinor'] as num?)?.toInt() ?? 0,
        outstandingMinor: (json['outstandingMinor'] as num?)?.toInt() ?? 0,
        placedAt: json['placedAt'] as String? ?? '',
        canCancel: json['canCancel'] == true,
        note: json['note'] as String? ?? '',
        receiptNumber: json['receiptNumber'] as String? ?? '',
        cancelReason: json['cancelReason'] as String? ?? '',
        chargeId: json['chargeId'] as String? ?? '',
        canHandOver: json['canHandOver'] == true,
        payBy: DateTime.tryParse(json['payBy'] as String? ?? '')?.toLocal(),
      );

  final String id;
  final String number;
  final String state;
  final String stateLabel;
  final String studentId;
  final String studentName;
  final String familyId;
  final String familyName;
  final List<StoreOrderLine> lines;
  final int amountMinor;
  final int paidMinor;
  final int outstandingMinor;
  final String placedAt;
  final bool canCancel;
  final String note;
  final String receiptNumber;
  final String cancelReason;

  /// The Finance Office's side only: the store charge behind the order (to take a payment at the counter), and
  /// whether it is paid and can be handed over.
  final String chargeId;
  final bool canHandOver;

  /// While nothing has been paid: when the order is cancelled, and its items go back to the store, if it is still unpaid.
  final DateTime? payBy;

  bool get isAwaitingPayment => state == 'awaiting_payment';
  bool get isReady => state == 'ready';
  bool get isOpen => isAwaitingPayment || isReady;
  String get description => [for (final l in lines) l.label].join(', ');
}

/// A family the parent pays for, with its store account(s) and what it owes the store.
class ShopFamily {
  const ShopFamily({required this.id, required this.displayName, required this.store});

  factory ShopFamily.fromJson(Map<String, dynamic> json) => ShopFamily(
        id: json['id'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
        store: FamilyStore.fromJson(readMap(json['store'])),
      );

  final String id;
  final String displayName;
  final FamilyStore store;
}

/// Everything the parent's store screen shows.
class ParentShop {
  const ParentShop({
    required this.open,
    required this.closedReason,
    required this.items,
    required this.children,
    required this.orders,
    required this.families,
    required this.maxQuantity,
    this.payWithinDays = 7,
    this.placed,
  });

  factory ParentShop.fromJson(Map<String, dynamic> json) => ParentShop(
        open: json['open'] == true,
        closedReason: json['closedReason'] as String? ?? '',
        items: [for (final i in readMaps(json['items'])) ShopItem.fromJson(i)],
        children: [for (final c in readMaps(json['children'])) ShopChild.fromJson(c)],
        orders: [for (final o in readMaps(json['orders'])) StoreOrderInfo.fromJson(o)],
        families: [for (final f in readMaps(json['families'])) ShopFamily.fromJson(f)],
        maxQuantity: (json['maxQuantity'] as num?)?.toInt() ?? 100,
        payWithinDays: (json['payWithinDays'] as num?)?.toInt() ?? 7,
        placed: json['order'] is Map ? StoreOrderInfo.fromJson(readMap(json['order'])) : null,
      );

  final bool open;
  final String closedReason;
  final List<ShopItem> items;
  final List<ShopChild> children;
  final List<StoreOrderInfo> orders;
  final List<ShopFamily> families;
  final int maxQuantity;

  /// An order with nothing paid towards it is cancelled after this many days.
  final int payWithinDays;

  /// After placing or cancelling: the order it was about.
  final StoreOrderInfo? placed;

  ShopFamily? family(String id) => families.where((f) => f.id == id).firstOrNull;
}

/// The Finance Office's list of parents' orders.
class StaffStoreOrders {
  const StaffStoreOrders({
    required this.orders,
    required this.count,
    required this.readyCount,
    required this.awaitingPaymentCount,
    required this.held,
    required this.parentsCanOrder,
    required this.closedReason,
  });

  factory StaffStoreOrders.fromJson(Map<String, dynamic> json) => StaffStoreOrders(
        orders: [for (final o in readMaps(json['orders'])) StoreOrderInfo.fromJson(o)],
        count: (json['count'] as num?)?.toInt() ?? 0,
        readyCount: (json['readyCount'] as num?)?.toInt() ?? 0,
        awaitingPaymentCount: (json['awaitingPaymentCount'] as num?)?.toInt() ?? 0,
        held: {for (final e in readMap(json['held']).entries) e.key: (e.value as num?)?.toInt() ?? 0},
        parentsCanOrder: json['parentsCanOrder'] == true,
        closedReason: json['closedReason'] as String? ?? '',
      );

  final List<StoreOrderInfo> orders;
  final int count;
  final int readyCount;
  final int awaitingPaymentCount;

  /// How many of each item (by item id) are held for orders not yet collected. They are already off the stock.
  final Map<String, int> held;
  final bool parentsCanOrder;
  final String closedReason;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "28 Dec": the day an unpaid order runs out.
String orderDay(DateTime moment) => '${moment.day} ${_months[moment.month - 1]}';

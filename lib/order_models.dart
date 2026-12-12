const maxPrintCopies = 9999;
const maxPrintPages = 10000;
const maxPrintRate = 999999999;
const maxPdfBytes = 20 * 1024 * 1024;
const printCopiesError = 'Enter a whole number from 1 to $maxPrintCopies.';
const printPagesError = 'Select up to $maxPrintPages pages per order.';
const pdfSizeError = 'Choose a PDF that is 20 MB or smaller.';

enum PaperSize {
  short('Short · 8.5 × 11 in'),
  a4('A4 · 210 × 297 mm'),
  long('Long · 8.5 × 13 in');

  const PaperSize(this.label);
  final String label;
}

enum PrintMode {
  blackAndWhite('Black and white'),
  color('Color'),
  mixed('Mixed: B&W + color');

  const PrintMode(this.label);
  final String label;
}

enum OrderStatus {
  pending('Pending'),
  accepted('Accepted'),
  printing('Printing'),
  readyForPickup('Ready for pickup'),
  completed('Completed'),
  rejected('Rejected');

  const OrderStatus(this.label);
  final String label;
}

class PrintRate {
  const PrintRate({required this.blackAndWhite, required this.color});

  factory PrintRate.fromJson(Map<String, dynamic> json) => PrintRate(
    blackAndWhite: json['blackAndWhite'] as int,
    color: json['color'] as int,
  );

  final int blackAndWhite;
  final int color;

  Map<String, dynamic> toJson() => {
    'blackAndWhite': blackAndWhite,
    'color': color,
  };
}

class RateTable {
  RateTable(Map<PaperSize, PrintRate> rates)
    : _rates = Map.unmodifiable(rates) {
    for (final size in PaperSize.values) {
      final rate = _rates[size];
      if (rate == null ||
          rate.blackAndWhite <= 0 ||
          rate.blackAndWhite > maxPrintRate ||
          rate.color <= 0 ||
          rate.color > maxPrintRate) {
        throw ArgumentError('Enter rates from 1 to $maxPrintRate pesos.');
      }
    }
  }

  factory RateTable.fromJson(Map<String, dynamic> json) => RateTable({
    for (final size in PaperSize.values)
      size: PrintRate.fromJson(json[size.name] as Map<String, dynamic>),
  });

  static final defaults = RateTable({
    PaperSize.short: const PrintRate(blackAndWhite: 3, color: 10),
    PaperSize.a4: const PrintRate(blackAndWhite: 4, color: 12),
    PaperSize.long: const PrintRate(blackAndWhite: 5, color: 15),
  });

  final Map<PaperSize, PrintRate> _rates;

  PrintRate operator [](PaperSize size) => _rates[size]!;

  Map<String, dynamic> toJson() => {
    for (final size in PaperSize.values) size.name: this[size].toJson(),
  };
}

class PrintQuote {
  const PrintQuote({
    required this.rate,
    required this.blackAndWhitePages,
    required this.colorPages,
    required this.copies,
  });

  factory PrintQuote.fromJson(Map<String, dynamic> json) => PrintQuote(
    rate: PrintRate.fromJson(json['rate'] as Map<String, dynamic>),
    blackAndWhitePages: json['blackAndWhitePages'] as int,
    colorPages: json['colorPages'] as int,
    copies: json['copies'] as int,
  );

  final PrintRate rate;
  final int blackAndWhitePages;
  final int colorPages;
  final int copies;

  int get blackAndWhiteSubtotal =>
      blackAndWhitePages * copies * rate.blackAndWhite;
  int get colorSubtotal => colorPages * copies * rate.color;
  int get total => blackAndWhiteSubtotal + colorSubtotal;

  Map<String, dynamic> toJson() => {
    'rate': rate.toJson(),
    'blackAndWhitePages': blackAndWhitePages,
    'colorPages': colorPages,
    'copies': copies,
  };
}

class OrderDraft {
  OrderDraft({
    required this.fileName,
    required this.pageCount,
    required List<int> pages,
    required List<int> colorPages,
    required this.paperSize,
    required this.mode,
    required this.doubleSided,
    required this.copies,
    required this.instructions,
    required this.customerName,
    required this.phone,
    required this.preferredPickup,
  }) : pages = List.unmodifiable(pages),
       colorPages = List.unmodifiable(colorPages);

  factory OrderDraft.fromJson(Map<String, dynamic> json) => OrderDraft(
    fileName: json['fileName'] as String,
    pageCount: json['pageCount'] as int,
    pages: List<int>.from(json['pages'] as List),
    colorPages: List<int>.from(json['colorPages'] as List),
    paperSize: PaperSize.values.byName(json['paperSize'] as String),
    mode: PrintMode.values.byName(json['mode'] as String),
    doubleSided: json['doubleSided'] as bool,
    copies: json['copies'] as int,
    instructions: json['instructions'] as String,
    customerName: json['customerName'] as String,
    phone: json['phone'] as String,
    preferredPickup: DateTime.parse(
      json['preferredPickup'] as String,
    ).toLocal(),
  );

  final String fileName;
  final int pageCount;
  final List<int> pages;
  final List<int> colorPages;
  final PaperSize paperSize;
  final PrintMode mode;
  final bool doubleSided;
  final int copies;
  final String instructions;
  final String customerName;
  final String phone;
  final DateTime preferredPickup;

  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'pageCount': pageCount,
    'pages': pages,
    'colorPages': colorPages,
    'paperSize': paperSize.name,
    'mode': mode.name,
    'doubleSided': doubleSided,
    'copies': copies,
    'instructions': instructions,
    'customerName': customerName,
    'phone': phone,
    'preferredPickup': preferredPickup.toUtc().toIso8601String(),
  };
}

class PrintOrder {
  const PrintOrder({
    required this.id,
    required this.draft,
    required this.quote,
    required this.createdAt,
    this.status = OrderStatus.pending,
    this.confirmedPickup,
    this.revisedTotal,
    this.revisionReason,
    this.revisionApproved = false,
    this.rejectionReason,
    this.rejectedAt,
    this.paid = false,
    this.paymentRecorded = false,
    this.deleting = false,
  });

  factory PrintOrder.fromJson(Map<String, dynamic> json) => PrintOrder(
    id: json['id'] as String,
    draft: OrderDraft.fromJson(json['draft'] as Map<String, dynamic>),
    quote: PrintQuote.fromJson(json['quote'] as Map<String, dynamic>),
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    status: OrderStatus.values.byName(json['status'] as String),
    confirmedPickup: DateTime.tryParse(
      json['confirmedPickup'] as String? ?? '',
    )?.toLocal(),
    revisedTotal: json['revisedTotal'] as int?,
    revisionReason: json['revisionReason'] as String?,
    revisionApproved: json['revisionApproved'] as bool,
    rejectionReason: json['rejectionReason'] as String?,
    rejectedAt: switch (json['rejectedAt']) {
      final String value => DateTime.tryParse(value)?.toLocal(),
      _ => null,
    },
    paid: json['paid'] as bool,
    paymentRecorded: json['paymentRecorded'] as bool? ?? false,
    deleting: json['deleting'] as bool? ?? false,
  );

  final String id;
  final OrderDraft draft;
  final PrintQuote quote;
  final DateTime createdAt;
  final OrderStatus status;
  final DateTime? confirmedPickup;
  final int? revisedTotal;
  final String? revisionReason;
  final bool revisionApproved;
  final String? rejectionReason;
  final DateTime? rejectedAt;
  final bool paid;
  final bool paymentRecorded;
  final bool deleting;

  int get total => revisedTotal ?? quote.total;
  bool get hasPayment => status == OrderStatus.completed && paid;
  bool get awaitsApproval => revisedTotal != null && !revisionApproved;
  bool get canReorder => status == OrderStatus.rejected && !deleting;

  PrintOrder copyWith({
    OrderStatus? status,
    DateTime? confirmedPickup,
    int? revisedTotal,
    String? revisionReason,
    bool? revisionApproved,
    String? rejectionReason,
    DateTime? rejectedAt,
    bool? paid,
    bool? paymentRecorded,
    bool? deleting,
  }) => PrintOrder(
    id: id,
    draft: draft,
    quote: quote,
    createdAt: createdAt,
    status: status ?? this.status,
    confirmedPickup: confirmedPickup ?? this.confirmedPickup,
    revisedTotal: revisedTotal ?? this.revisedTotal,
    revisionReason: revisionReason ?? this.revisionReason,
    revisionApproved: revisionApproved ?? this.revisionApproved,
    rejectionReason: rejectionReason ?? this.rejectionReason,
    rejectedAt: rejectedAt ?? this.rejectedAt,
    paid: paid ?? this.paid,
    paymentRecorded: paymentRecorded ?? this.paymentRecorded,
    deleting: deleting ?? this.deleting,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'draft': draft.toJson(),
    'quote': quote.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'status': status.name,
    'confirmedPickup': confirmedPickup?.toUtc().toIso8601String(),
    'revisedTotal': revisedTotal,
    'revisionReason': revisionReason,
    'revisionApproved': revisionApproved,
    'rejectionReason': rejectionReason,
    if (rejectedAt case final value?)
      'rejectedAt': value.toUtc().toIso8601String(),
    'paid': paid,
    if (paymentRecorded) 'paymentRecorded': true,
    'deleting': deleting,
  };
}

class PaymentRecord {
  const PaymentRecord({
    required this.orderId,
    required this.amount,
    required this.orderCreatedAt,
    this.method = 'payAtPickup',
    this.collectedAt,
    this.staffUid,
  });

  factory PaymentRecord.forOrder(
    PrintOrder order, {
    DateTime? collectedAt,
    String? staffUid,
  }) => PaymentRecord(
    orderId: order.id,
    amount: order.total,
    orderCreatedAt: order.createdAt,
    collectedAt: collectedAt,
    staffUid: staffUid,
  );

  factory PaymentRecord.fromJson(Map<String, dynamic> json) => PaymentRecord(
    orderId: json['orderId'] as String,
    amount: json['amount'] as int,
    method: json['method'] as String,
    orderCreatedAt: DateTime.parse(json['orderCreatedAt'] as String),
    collectedAt: switch (json['collectedAt']) {
      final String value => DateTime.parse(value),
      _ => null,
    },
    staffUid: json['staffUid'] as String?,
  );

  final String orderId;
  final int amount;
  final String method;
  final DateTime orderCreatedAt;
  final DateTime? collectedAt;
  final String? staffUid;

  DateTime get reportDate => collectedAt ?? orderCreatedAt;

  Map<String, dynamic> toJson() => {
    'orderId': orderId,
    'amount': amount,
    'method': method,
    'orderCreatedAt': orderCreatedAt.toUtc().toIso8601String(),
    'collectedAt': collectedAt?.toUtc().toIso8601String(),
    'staffUid': staffUid,
  };
}

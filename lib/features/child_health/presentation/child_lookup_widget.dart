import '/components/clinical_care_ui.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '/components/clinical_navigation_shell.dart';
import '/components/clinical_workspace_components.dart';
import '/components/dawa_design_system.dart';
import '/features/child_health/data/child_health_repository.dart';
import '/features/child_health/domain/child_age.dart';
import '/features/child_health/domain/child_health_id.dart';
import '/features/child_health/presentation/child_health_widget.dart';
import '/flutter_flow/flutter_flow_util.dart';

/// Find a child by the Child Health ID on the mother's DawaMom card: scan the
/// QR code or type the ID. Access follows the child record's own rules.
class ChildLookupWidget extends StatefulWidget {
  const ChildLookupWidget({super.key, this.repository, this.wrapInShell = true});

  final ChildHealthRepository? repository;
  final bool wrapInShell;

  static String routeName = 'ChildLookup';
  static String routePath = '/childLookup';

  @override
  State<ChildLookupWidget> createState() => _ChildLookupWidgetState();
}

class _ChildLookupWidgetState extends State<ChildLookupWidget> {
  late final ChildHealthRepository _repository = widget.repository ?? ChildHealthRepository();
  final _input = TextEditingController();
  bool _searching = false;
  String? _message;
  String _messageTitle = 'Not found';
  ChildLookupResult? _result;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _find([String? raw]) async {
    final id = ChildHealthId.normalize(raw ?? _input.text);
    if (id == null) {
      setState(() {
        _result = null;
        _message = 'Enter a Child Health ID like DWC-7KQM-X3PA.';
      });
      return;
    }
    _input.text = id;
    setState(() {
      _searching = true;
      _message = null;
      _result = null;
    });
    try {
      final result = await _repository.findByHealthId(id);
      if (!mounted) return;
      setState(() {
        _searching = false;
        _result = result;
        _messageTitle = 'Not found';
        _message = result == null ? 'No child has this ID. Check it with the mother.' : null;
      });
    } on ChildHealthException catch (error) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _messageTitle = 'Could not open the record';
        _message = error.message;
      });
    }
  }

  Future<void> _scan() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _ScannerPage()),
    );
    if (scanned != null && mounted) {
      await _find(scanned);
      // A scanned card goes straight to the book once the match shows.
      if (_result != null && mounted) {
        ClinicalFeedback.success();
        await Future<void>.delayed(const Duration(milliseconds: 650));
        if (mounted && _result != null) _open(_result!);
      }
    }
  }

  /// Opens the child's digital health book, ready to update.
  void _open(ChildLookupResult result) => context.pushNamed(
        ChildHealthWidget.routeName,
        queryParameters: {'childId': result.childId, 'view': 'book'},
      );

  @override
  Widget build(BuildContext context) {
    final body = Material(
      color: Colors.transparent,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                    label: const Text('Patients'),
                  ),
                ),
                Semantics(header: true, child: Text('Find a child', style: DawaTextStyles.pageTitle)),
                const SizedBox(height: 4),
                Text(
                  'Scan the QR code on the mother’s DawaMom app, or type the Child Health ID.',
                  style: DawaTextStyles.secondary,
                ),
                const SizedBox(height: 20),
                DawaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('child-lookup-scan'),
                        onPressed: _searching ? null : _scan,
                        icon: const Icon(Icons.qr_code_scanner_rounded),
                        label: const Text('Scan QR code'),
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                      ),
                      const SizedBox(height: 16),
                      Row(children: [
                        const Expanded(child: Divider(color: DawaTokens.border)),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text('or', style: DawaTextStyles.secondary),
                        ),
                        const Expanded(child: Divider(color: DawaTokens.border)),
                      ]),
                      const SizedBox(height: 16),
                      TextField(
                        key: const ValueKey('child-lookup-input'),
                        controller: _input,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _find(),
                        decoration: const InputDecoration(
                          labelText: 'Child Health ID',
                          hintText: 'DWC-7KQM-X3PA',
                          prefixIcon: Icon(Icons.badge_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        key: const ValueKey('child-lookup-find'),
                        onPressed: _searching ? null : () => _find(),
                        child: _searching
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Text('Find child'),
                      ),
                    ],
                  ),
                ),
                if (_message != null) ...[
                  const SizedBox(height: 16),
                  ClinicalInlineBanner(
                    tone: ClinicalBannerTone.warning,
                    title: _messageTitle,
                    message: _message!,
                  ),
                ],
                if (_result != null) ...[
                  const SizedBox(height: 16),
                  TweenAnimationBuilder<double>(
                    key: ValueKey('lookup-found-${_result!.childId}'),
                    tween: Tween(begin: 0, end: 1),
                    duration: MediaQuery.maybeDisableAnimationsOf(context) == true
                        ? Duration.zero
                        : const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, c) => Opacity(
                      opacity: t,
                      child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: c),
                    ),
                    child: DawaCard(
                    key: const ValueKey('child-lookup-result'),
                    onTap: () => _open(_result!),
                    // On a phone the button goes under the child, so the
                    // name and mother's name keep the full width.
                    child: LayoutBuilder(builder: (context, constraints) {
                      final details = Row(children: [
                        DawaAvatarCircle(name: _result!.name, size: 40),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(_result!.name, style: DawaTextStyles.cardTitle),
                            Text(
                              [
                                if (_result!.dateOfBirth != null)
                                  '${ChildAge.label(_result!.dateOfBirth!, DateTime.now())} · born ${dateTimeFormat('d MMM y', _result!.dateOfBirth!)}',
                                if (_result!.motherName != null) 'Mother: ${_result!.motherName}',
                              ].join('\n'),
                              style: DawaTextStyles.secondary,
                            ),
                          ]),
                        ),
                      ]);
                      final open = FilledButton.icon(
                        key: const ValueKey('child-lookup-open-book'),
                        onPressed: () => _open(_result!),
                        icon: const Icon(Icons.menu_book_outlined, size: 18),
                        label: const Text('Open health book'),
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                      );
                      return constraints.maxWidth < 440
                          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              details,
                              const SizedBox(height: 12),
                              open,
                            ])
                          : Row(children: [Expanded(child: details), const SizedBox(width: 8), open]);
                    }),
                  ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return widget.wrapInShell ? ClinicalNavigationShell(child: body) : body;
  }
}

/// Camera view that returns the first `dawa-child:` code it sees and ignores
/// every other QR code.
class _ScannerPage extends StatefulWidget {
  const _ScannerPage();

  @override
  State<_ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<_ScannerPage> with SingleTickerProviderStateMixin {
  bool _done = false;
  bool _cameraUnavailable = false;

  /// Plays once when a card is read: the brackets turn green, then the
  /// scanner closes, so the nurse sees it worked before the record opens.
  late final AnimationController _found =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 280));

  @override
  void dispose() {
    _found.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_done) return;
    for (final code in capture.barcodes) {
      final id = ChildHealthId.normalize(code.rawValue);
      if (id != null && (code.rawValue ?? '').toLowerCase().startsWith(ChildHealthId.qrPrefix)) {
        _done = true;
        ClinicalFeedback.select();
        if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
          _found.value = 1;
        } else {
          await _found.forward();
        }
        if (mounted) Navigator.of(context).pop(id);
        return;
      }
    }
  }

  Widget _unavailable(BuildContext context) {
    if (!_cameraUnavailable) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_cameraUnavailable) setState(() => _cameraUnavailable = true);
      });
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.no_photography_outlined, color: Colors.white, size: 40),
          const SizedBox(height: 16),
          Text(
            'The camera is not available. Type the Child Health ID instead.',
            textAlign: TextAlign.center,
            style: DawaTextStyles.body.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 20),
          FilledButton(
            key: const ValueKey('child-scan-type-instead'),
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            child: const Text('Type the ID'),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          iconTheme: const IconThemeData(color: Colors.white),
          title: const Text('Scan Child Health ID'),
        ),
        body: Stack(children: [
          MobileScanner(
            onDetect: _onDetect,
            errorBuilder: (context, error) => _unavailable(context),
          ),
          if (!_cameraUnavailable) ...[
            Center(child: _Viewfinder(found: _found)),
            Positioned(
              left: 24,
              right: 24,
              bottom: 32,
              child: Text(
                'Point the camera at the QR on the printed health card or in the mother’s DawaMom app.',
                textAlign: TextAlign.center,
                style: DawaTextStyles.body.copyWith(color: Colors.white),
              ),
            ),
          ],
        ]),
      );
}


/// Corner brackets and a sweeping line, so it is clear where the card goes.
/// The brackets turn green when a card is read.
class _Viewfinder extends StatefulWidget {
  const _Viewfinder({required this.found});

  final Animation<double> found;

  @override
  State<_Viewfinder> createState() => _ViewfinderState();
}

class _ViewfinderState extends State<_Viewfinder> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: SizedBox(
          width: 240,
          height: 240,
          child: AnimatedBuilder(
            animation: Listenable.merge([_c, widget.found]),
            builder: (context, _) => CustomPaint(
                painter: _ViewfinderPainter(_c.value, Curves.easeOutCubic.transform(widget.found.value))),
          ),
        ),
      );
}

class _ViewfinderPainter extends CustomPainter {
  _ViewfinderPainter(this.t, [this.found = 0]);
  final double t;
  final double found;

  @override
  void paint(Canvas canvas, Size size) {
    final corner = Paint()
      ..color = Color.lerp(Colors.white, DawaTokens.statusSuccess, found)!
      ..strokeWidth = 4 + found
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const l = 34.0;
    final w = size.width, h = size.height;
    for (final (x, y, dx, dy) in [(0.0, 0.0, 1.0, 1.0), (w, 0.0, -1.0, 1.0), (0.0, h, 1.0, -1.0), (w, h, -1.0, -1.0)]) {
      canvas.drawLine(Offset(x, y), Offset(x + l * dx, y), corner);
      canvas.drawLine(Offset(x, y), Offset(x, y + l * dy), corner);
    }
    if (found > 0) return; // Read: hold still on the green brackets.
    final y = 16 + (h - 32) * t;
    final line = Paint()
      ..shader = const LinearGradient(colors: [Color(0x0060A5FA), Color(0xFF60A5FA), Color(0x0060A5FA)])
          .createShader(Rect.fromLTWH(16, y, w - 32, 2));
    canvas.drawRect(Rect.fromLTWH(16, y, w - 32, 2.5), line);
  }

  @override
  bool shouldRepaint(_ViewfinderPainter old) => old.t != t || old.found != found;
}

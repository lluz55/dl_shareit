import 'dart:io';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models/device.dart';
import 'models/session.dart';
import 'models/transfer.dart';
import 'services/discovery_service.dart';
import 'services/file_picker_service.dart';
import 'services/first_run_store.dart';
import 'services/history_service.dart';
import 'services/local_share_server.dart'
    show LocalShareServer, IncomingPairingRequest, SelectionEvent;
import 'services/transfer_client.dart';
import 'services/settings_store.dart';
import 'services/theme_engine.dart';

class AppThemePreset {
  final String id;
  final String name;
  final Color lightSeed;
  final Color darkSeed;

  const AppThemePreset({
    required this.id,
    required this.name,
    required this.lightSeed,
    required this.darkSeed,
  });
}

const List<AppThemePreset> appThemePresets = [
  AppThemePreset(
    id: 'indigo',
    name: 'Índigo',
    lightSeed: Color(0xff6366f1),
    darkSeed: Color(0xff818cf8),
  ),
  AppThemePreset(
    id: 'teal',
    name: 'Teal',
    lightSeed: Color(0xff0f766e),
    darkSeed: Color(0xff2dd4bf),
  ),
  AppThemePreset(
    id: 'emerald',
    name: 'Esmeralda',
    lightSeed: Color(0xff15803d),
    darkSeed: Color(0xff34d399),
  ),
  AppThemePreset(
    id: 'rose',
    name: 'Rosa',
    lightSeed: Color(0xffbe123c),
    darkSeed: Color(0xfffb7185),
  ),
  AppThemePreset(
    id: 'amber',
    name: 'Âmbar',
    lightSeed: Color(0xffb45309),
    darkSeed: Color(0xfffbbf24),
  ),
  AppThemePreset(
    id: 'orange',
    name: 'Laranja',
    lightSeed: Color(0xffc2410c),
    darkSeed: Color(0xfffb923c),
  ),
  AppThemePreset(
    id: 'purple',
    name: 'Roxo',
    lightSeed: Color(0xff7e22ce),
    darkSeed: Color(0xffc084fc),
  ),
];

void main() {
  runApp(const ShareItApp());
}

class ShareItApp extends StatefulWidget {
  const ShareItApp({super.key, this.initialHasScanned = false});

  final bool initialHasScanned;

  @override
  State<ShareItApp> createState() => _ShareItAppState();
}

class _ShareItAppState extends State<ShareItApp> {
  late final ThemeEngine _themeEngine;

  @override
  void initState() {
    super.initState();
    _themeEngine = ThemeEngine(
      SettingsStore(
        resolveAppSupportDir: () async =>
            (await getApplicationSupportDirectory()).path,
      ),
    );
    _themeEngine.loadSettings();
  }

  @override
  void dispose() {
    _themeEngine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeEngine,
      builder: (context, _) {
        return DynamicColorBuilder(
          builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
            final preset = appThemePresets.firstWhere(
              (p) => p.id == _themeEngine.colorTheme,
              orElse: () => appThemePresets.first,
            );

            final lightColorScheme =
                (lightDynamic != null && _themeEngine.useDynamicColor)
                    ? lightDynamic
                    : ColorScheme.fromSeed(
                        seedColor: preset.lightSeed,
                        brightness: Brightness.light,
                      );

            final darkColorScheme =
                (darkDynamic != null && _themeEngine.useDynamicColor)
                    ? darkDynamic
                    : ColorScheme.fromSeed(
                        seedColor: preset.darkSeed,
                        brightness: Brightness.dark,
                      );

            return MaterialApp(
              title: 'DL ShareIt',
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                colorScheme: lightColorScheme,
                useMaterial3: true,
                bottomSheetTheme: const BottomSheetThemeData(
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                ),
              ),
              darkTheme: ThemeData(
                colorScheme: darkColorScheme,
                useMaterial3: true,
                bottomSheetTheme: const BottomSheetThemeData(
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                ),
              ),
              themeMode: _themeEngine.themeMode,
              home: HomeScreen(
                themeEngine: _themeEngine,
                initialHasScanned: widget.initialHasScanned,
              ),
            );
          },
        );
      },
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.themeEngine,
    this.initialHasScanned = false,
  });

  final ThemeEngine themeEngine;
  final bool initialHasScanned;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late DeviceIdentity _identity;
  LocalShareServer? _server;
  static const _networkChannel = MethodChannel('dl_shareit/network');
  final _discovery = DiscoveryService(
    acquireMulticastLock: () =>
        _networkChannel.invokeMethod('acquireMulticastLock'),
    releaseMulticastLock: () =>
        _networkChannel.invokeMethod('releaseMulticastLock'),
  );
  final _filePicker = FilePickerService();
  final _firstRunStore = FirstRunStore();
  final _historyService = HistoryService();
  final _settingsStore = SettingsStore(
    resolveAppSupportDir: () async =>
        (await getApplicationSupportDirectory()).path,
  );
  final _transferClient = TransferClient();
  final _textController = TextEditingController();
  final _files = <TransferFile>[];
  final _peers = <DiscoveredPeer>[];
  final _selectedPeerIds = <String>{};
  final _sessions = <String, PairingSession>{};
  final _progresses = <String, TransferProgress?>{};
  final _messageQueue = <MessageRecord>[];
  MdnsAdvertisement? _advertisement;
  String _status = 'Starting local receiver';
  String? _copyableError;
  bool _busy = false;
  bool _isScanning = false;
  String? _receiveDirPath;
  // key = selector device id, value = selector identity
  final _incomingSelectors = <String, DeviceIdentity>{};
  VoidCallback? _onPeersChanged;
  VoidCallback? _onSessionsChanged;

  @override
  void initState() {
    super.initState();
    _start();
    _loadHistory();
    _textController.addListener(_onTextChanged);
    if (!widget.initialHasScanned) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showTutorialIfNeeded(),
      );
    }
  }

  void _onTextChanged() {
    setState(() {});
  }

  Future<void> _start() async {
    final fallbackDeviceName = Platform.localHostname.isEmpty
        ? 'DL ShareIt'
        : Platform.localHostname;
    _identity = DeviceIdentity.local(name: fallbackDeviceName, port: 0);
    final settings = await _settingsStore.readSettings();
    if (!mounted) return;
    final savedDeviceName = (settings['deviceName'] as String?)?.trim();
    if (savedDeviceName != null && savedDeviceName.isNotEmpty) {
      _identity = DeviceIdentity(
        id: _identity.id,
        name: savedDeviceName,
        port: _identity.port,
      );
    }

    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      _server = LocalShareServer(
        identity: _identity,
        receiveDirectory: Directory.systemTemp,
      );
      _receiveDirPath = Directory.systemTemp.path;
      _status = 'Listening on port 4000';
      return;
    }

    final baseDir = Platform.isAndroid
        ? (await getExternalStorageDirectory())!
        : Directory(p.join(Platform.environment['HOME']!, 'Downloads'));
    final receiveDir = Directory(p.join(baseDir.path, 'dl_shareit'));
    _receiveDirPath = receiveDir.path;
    _server = LocalShareServer(
      identity: _identity,
      receiveDirectory: receiveDir,
    );
    try {
      final port = await _server!.start();
      _identity = DeviceIdentity(
        id: _identity.id,
        name: _identity.name,
        port: port,
      );
      _advertisement = MdnsAdvertisement(
        _identity,
        acquireMulticastLock: () =>
            _networkChannel.invokeMethod('acquireMulticastLock'),
        releaseMulticastLock: () =>
            _networkChannel.invokeMethod('releaseMulticastLock'),
      );
      await _advertisement!.start();
      _server!.onPairingRequest.listen(_handleIncomingPairing);
      _server!.onProgress.listen((progress) {
        final sid = progress.sessionId;
        if (sid == null) return;
        setState(() {
          _progresses[sid] = progress;
          final cur = _sessions[sid];
          if (progress.totalSentBytes >= progress.totalBytes) {
            _status = 'Received ${progress.fileName}';
            if (cur != null && cur.state == SessionState.transferring) {
              _sessions[sid] = cur.transition(SessionState.completed);
            }
          } else {
            _status = 'Receiving ${progress.fileName}';
            if (cur != null && cur.state == SessionState.paired) {
              _sessions[sid] = cur.transition(SessionState.transferring);
            }
          }
          _onSessionsChanged?.call();
        });
        _persistHistory();
      });
      _server!.onReceivedText.listen(_handleIncomingText);
      _server!.onPeerAnnounced.listen(_handlePeerAnnouncement);
      _server!.onSelectionChanged.listen(_handleSelectionChanged);
      setState(() {
        _status = 'Listening on port $port';
      });
    } catch (error) {
      _showError('Local receiver failed: $error');
    }
  }

  Future<void> _loadHistory() async {
    final history = await _historyService.read();
    if (!mounted) return;
    setState(() {
      _sessions
        ..clear()
        ..addAll(history.sessions);
      _progresses
        ..clear()
        ..addAll(history.progresses);
      _messageQueue
        ..clear()
        ..addAll(history.messages);
      if (history.sessions.isNotEmpty || history.messages.isNotEmpty) {
        _status =
            'Loaded ${history.sessions.length} saved transfer(s) and ${history.messages.length} message(s)';
      }
    });
  }

  Future<void> _persistHistory() {
    return _historyService.write(
      sessions: _sessions,
      progresses: _progresses,
      messages: _messageQueue,
    );
  }

  Future<void> _clearTransferHistory() async {
    if (!mounted) return;
    setState(() {
      _sessions.clear();
      _progresses.clear();
      _status = 'Transfer history cleared';
      _onSessionsChanged?.call();
    });
    await _persistHistory();
  }

  Future<void> _clearMessages() async {
    setState(() {
      _messageQueue.clear();
      _status = 'Messages cleared';
    });
    await _persistHistory();
  }

  Future<void> _deleteMessage(MessageRecord message) async {
    setState(() {
      _messageQueue.remove(message);
      _status = 'Message deleted';
    });
    await _persistHistory();
  }

  void _clearSelectedFiles() {
    setState(() {
      _files.clear();
      _status = 'Selected files cleared';
    });
  }

  Future<void> _deleteReceivedFiles() async {
    final path = _receiveDirPath;
    if (path == null || path.isEmpty) {
      setState(() => _status = 'No received files directory set');
      return;
    }
    final dir = Directory(path);
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        await entity.delete(recursive: true);
      }
    }
    if (!mounted) return;
    setState(() => _status = 'Received files deleted');
  }

  Future<bool> _confirmDestructiveAction(String title, String message) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  void dispose() {
    _textController.removeListener(_onTextChanged);
    _textController.dispose();
    _discovery.stop();
    _advertisement?.stop();
    _server?.stop();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    setState(() {
      _busy = true;
      _status = 'Opening file picker';
    });

    try {
      final selected = await _filePicker.pickFiles();
      if (selected.isEmpty) {
        setState(() => _status = 'No files selected');
        return;
      }

      final picked = <TransferFile>[];
      for (final file in selected) {
        final path = file.path;
        picked.add(
          TransferFile(
            path: path,
            name: file.name.isEmpty ? p.basename(path) : file.name,
            size: file.size,
          ),
        );
      }

      setState(() {
        _files.addAll(picked);
        _status = picked.isEmpty
            ? 'Selected files could not be opened by path'
            : 'Added ${picked.length} file(s)';
      });
    } catch (error) {
      _showError('File picker failed. Paste a file path instead. $error');
    } finally {
      setState(() => _busy = false);
    }
  }

  void _showError(String message) {
    setState(() {
      _status = message;
      _copyableError = message;
    });
  }

  Future<void> _copyError() async {
    final error = _copyableError;
    if (error == null) return;
    await Clipboard.setData(ClipboardData(text: error));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Error copied')));
  }

  Future<void> _handleIncomingPairing(IncomingPairingRequest request) async {
    if (!mounted) {
      request.refuse();
      return;
    }
    final session = PairingSession(
      id: request.sessionId,
      local: _identity,
      remote: DeviceIdentity(id: 'sender', name: request.senderName, port: 0),
      pin: request.pin,
      state: SessionState.pairingRequested,
    );
    setState(() {
      _sessions[request.sessionId] = session;
      _status = 'Pairing request from ${request.senderName}';
      _onSessionsChanged?.call();
    });
    await _persistHistory();
    if (!mounted) {
      request.refuse();
      return;
    }
    final accepted =
        await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: Text('Transfer from ${request.senderName}'),
            content: Text(
              'PIN ${request.pin}\n\nVerify this matches the sender\'s PIN.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Refuse'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Accept'),
              ),
            ],
          ),
        ) ??
        false;
    if (accepted) {
      setState(() {
        _sessions[request.sessionId] = session.transition(SessionState.paired);
        _status = 'Connected. Waiting for files...';
        _onSessionsChanged?.call();
      });
      await _persistHistory();
      request.accept();
    } else {
      setState(() {
        _sessions[request.sessionId] = session.transition(SessionState.refused);
        _status = 'Pairing refused';
        _onSessionsChanged?.call();
      });
      await _persistHistory();
      request.refuse();
    }
  }

  Future<void> _handleIncomingText(ReceivedText received) async {
    if (!mounted) return;
    final message = MessageRecord.fromReceivedText(received);
    setState(() {
      _messageQueue.insert(0, message);
      if (_messageQueue.length > 100) {
        _messageQueue.removeRange(100, _messageQueue.length);
      }
      _status = 'Message received from ${received.senderName}';
      final cur = _sessions[received.sessionId];
      if (cur != null) {
        _sessions[received.sessionId] = cur.copyWith(
          state: SessionState.completed,
          text: received.text,
        );
      }
    });
    await _persistHistory();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Message from ${received.senderName}'),
        content: SelectableText(received.text),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: received.text));
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Copy & Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _renameDevice() async {
    final controller = TextEditingController(text: _identity.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Device name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(labelText: 'Name visible to peers'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    final trimmed = name?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed == _identity.name) {
      return;
    }
    final updated = DeviceIdentity(
      id: _identity.id,
      name: trimmed,
      port: _identity.port,
    );
    setState(() {
      _identity = updated;
      _server?.identity = updated;
      _status = 'Device name updated';
    });
    await _settingsStore.saveDeviceName(trimmed);
    if (_advertisement != null) {
      await _advertisement?.stop();
      _advertisement = MdnsAdvertisement(
        _identity,
        acquireMulticastLock: () =>
            _networkChannel.invokeMethod('acquireMulticastLock'),
        releaseMulticastLock: () =>
            _networkChannel.invokeMethod('releaseMulticastLock'),
      );
      await _advertisement?.start();
    }
  }

  void _showSettings() {
    _showBottomSheet(
      context,
      _SettingsBottomSheet(
        themeEngine: widget.themeEngine,
        selectedFilesCount: _files.length,
        messagesCount: _messageQueue.length,
        transfersCount: _sessions.length,
        onClearSelectedFiles: _files.isEmpty ? null : _clearSelectedFiles,
        onClearMessages: _messageQueue.isEmpty
            ? null
            : () async {
                if (await _confirmDestructiveAction(
                  'Delete messages?',
                  'This removes all saved messages from this device.',
                )) {
                  await _clearMessages();
                }
              },
        onDeleteReceivedFiles: () async {
          if (await _confirmDestructiveAction(
            'Delete received files?',
            'This deletes files saved in the DL ShareIt receive folder.',
          )) {
            await _deleteReceivedFiles();
          }
        },
        onClearTransferHistory: _sessions.isEmpty
            ? null
            : () async {
                if (await _confirmDestructiveAction(
                  'Clear transfer history?',
                  'This removes transfer records but keeps saved files and messages.',
                )) {
                  await _clearTransferHistory();
                }
              },
      ),
    );
  }

  void _handlePeerAnnouncement(DiscoveredPeer peer) {
    if (peer.identity.id == _identity.id) return;
    setState(() {
      final index = _peers.indexWhere((p) => p.identity.id == peer.identity.id);
      if (index >= 0) {
        _peers[index] = peer;
      } else {
        _peers.add(peer);
      }
      _status = 'Discovered ${peer.identity.name}';
    });
    _onPeersChanged?.call();
  }

  void _handleSelectionChanged(SelectionEvent event) {
    if (!mounted) return;
    setState(() {
      if (event.selected) {
        _incomingSelectors[event.selector.id] = event.selector;
      } else {
        _incomingSelectors.remove(event.selector.id);
      }
    });
  }

  Future<void> _showTutorialIfNeeded() async {
    if (!await _firstRunStore.shouldShowTutorial() || !mounted) return;
    await _showTutorial();
    await _firstRunStore.markTutorialSeen();
  }

  Future<void> _showTutorial() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('First transfer'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _TutorialStep(
              icon: Icons.folder_open,
              text: 'Choose files or type a message.',
            ),
            SizedBox(height: 12),
            _TutorialStep(
              icon: Icons.radar,
              text: 'Scan for devices on the same Wi-Fi.',
            ),
            SizedBox(height: 12),
            _TutorialStep(
              icon: Icons.checklist,
              text: 'Select one or more peers to send to.',
            ),
            SizedBox(height: 12),
            _TutorialStep(
              icon: Icons.pin,
              text: 'Compare the PIN before accepting.',
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Start'),
          ),
        ],
      ),
    );
  }

  Future<void> _scan() async {
    setState(() {
      _busy = true;
      _isScanning = true;
      _status = 'Scanning LAN';
    });
    try {
      await for (final peers in _discovery.scan()) {
        setState(() {
          _peers
            ..clear()
            ..addAll(peers.where((peer) => peer.identity.id != _identity.id));
          _selectedPeerIds.removeWhere(
            (id) => !_peers.any((p) => p.identity.id == id),
          );
          _status = _peers.isEmpty
              ? 'No peers found'
              : 'Found ${_peers.length} peer(s)';
        });
        _onPeersChanged?.call();
      }
    } catch (error) {
      _showError('Discovery failed: $error');
    } finally {
      setState(() {
        _busy = false;
        _isScanning = false;
      });
    }
  }

  void _togglePeer(DiscoveredPeer peer) {
    final wasSelected = _selectedPeerIds.contains(peer.identity.id);
    setState(() {
      if (wasSelected) {
        _selectedPeerIds.remove(peer.identity.id);
      } else {
        _selectedPeerIds.add(peer.identity.id);
      }
    });
    _announceToPeer(peer, selected: !wasSelected);
    _onPeersChanged?.call();
  }

  Future<void> _announceToPeer(DiscoveredPeer peer, {bool? selected}) async {
    try {
      await _transferClient.announce(
        peerBaseUri: peer.baseUri,
        localIdentity: _identity,
        selected: selected,
      );
    } catch (e) {
      log('Failed to announce to peer: $e');
    }
  }

  Future<void> _sendToSelected() async {
    final files = List<TransferFile>.from(_files);
    final text = _textController.text.trim();

    if (files.isEmpty && text.isEmpty) {
      setState(() => _status = 'Add files or a message to send');
      return;
    }

    final peers = _peers
        .where((p) => _selectedPeerIds.contains(p.identity.id))
        .toList();
    if (peers.isEmpty) {
      setState(() => _status = 'Select at least one peer');
      return;
    }

    final sessions = {
      for (final peer in peers)
        peer.identity.id: PairingSession.start(
          local: _identity,
          remote: peer.identity,
          files: files,
          text: text.isEmpty ? null : text,
        ),
    };

    setState(() {
      _busy = true;
      _sessions
        ..clear()
        ..addAll(sessions);
      _progresses
        ..clear()
        ..addAll({for (final id in sessions.keys) id: null});
      _copyableError = null;
      _status = 'Pairing…';
      _onSessionsChanged?.call();
    });
    await _persistHistory();

    final confirmed = await _confirmMultiPairing(
      peers: peers,
      sessions: sessions,
    );

    if (!confirmed) {
      setState(() {
        _busy = false;
        for (final id in sessions.keys) {
          _sessions[id] = sessions[id]!.transition(SessionState.refused);
        }
        _status = 'Cancelled';
        _onSessionsChanged?.call();
      });
      await _persistHistory();
      return;
    }

    setState(() {
      _status = 'Sending to ${peers.length} peer(s)…';
    });

    await Future.wait(
      peers.map(
        (peer) => _sendToPeer(peer, sessions[peer.identity.id]!, files, text),
      ),
    );

    setState(() {
      _busy = false;
      final allDone = _sessions.values.every(
        (s) => s.state == SessionState.completed,
      );
      _status = allDone
          ? (peers.length == 1 ? 'Transfer complete' : 'All transfers complete')
          : 'Done (some transfers failed)';
    });
    await _persistHistory();
  }

  Future<void> _sendToPeer(
    DiscoveredPeer peer,
    PairingSession session,
    List<TransferFile> files,
    String text,
  ) async {
    final peerId = peer.identity.id;
    setState(() {
      _sessions[peerId] = session
          .transition(SessionState.paired)
          .transition(SessionState.transferring);
      _onSessionsChanged?.call();
    });
    await _persistHistory();
    try {
      await _transferClient.send(
        peerBaseUri: peer.baseUri,
        sessionId: session.id,
        pin: session.pin,
        senderName: _identity.name,
        files: files,
        text: text.isEmpty ? null : text,
        onProgress: (prog) {
          setState(() {
            _progresses[peerId] = prog;
            _onSessionsChanged?.call();
          });
          _persistHistory();
        },
      );
      await _persistHistory();
      setState(() {
        _sessions[peerId] = _sessions[peerId]!.transition(
          SessionState.completed,
        );
        _onSessionsChanged?.call();
      });
      await _persistHistory();
    } catch (error) {
      setState(() {
        final cur = _sessions[peerId];
        if (cur != null &&
            (cur.state == SessionState.paired ||
                cur.state == SessionState.transferring)) {
          _sessions[peerId] = cur.transition(
            SessionState.error,
            message: error.toString(),
          );
        }
        _copyableError = 'Failed → ${peer.identity.name}: $error';
        _status = _copyableError!;
        _onSessionsChanged?.call();
      });
      await _persistHistory();
    }
  }

  Future<bool> _confirmMultiPairing({
    required List<DiscoveredPeer> peers,
    required Map<String, PairingSession> sessions,
  }) async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: Text(
              peers.length == 1
                  ? 'Send to ${peers.first.identity.name}?'
                  : 'Send to ${peers.length} peers?',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final peer in peers)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(child: Text(peer.identity.name)),
                        const SizedBox(width: 16),
                        Text(
                          'PIN ${sessions[peer.identity.id]!.pin}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Send'),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _openFileOptions(BuildContext context, String filePath) {
    final fileName = p.basename(filePath);
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.insert_drive_file,
                        color: colors.onPrimaryContainer,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            fileName,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            filePath,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context).pop();
                    _showQuickPreview(context, filePath);
                  },
                  icon: const Icon(Icons.visibility_outlined),
                  label: const Text('Visualizar'),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () async {
                    Navigator.of(context).pop();
                    final result = await OpenFilex.open(filePath);
                    if (result.type != ResultType.done && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Não foi possível abrir o arquivo: ${result.message}',
                          ),
                          backgroundColor: colors.error,
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Abrir Arquivo'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () async {
                    Navigator.of(context).pop();
                    await _openInNativeManager(context, File(filePath).parent);
                  },
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Mostrar no Gerenciador de Arquivos'),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openTransferLocation(
    BuildContext context,
    PairingSession session,
  ) async {
    final path = _transferLocationPath(session);
    if (path == null) return;
    await _openInNativeManager(context, File(path));
  }

  String? _transferLocationPath(PairingSession session) {
    if (session.remote.id == 'sender') {
      if (_receiveDirPath == null || _receiveDirPath!.isEmpty) {
        return null;
      }
      return p.join(_receiveDirPath!, session.id);
    }
    final sentFiles = session.files;
    if (sentFiles == null || sentFiles.isEmpty) {
      return null;
    }
    return sentFiles.first.path;
  }

  Future<void> _openInNativeManager(
    BuildContext context,
    FileSystemEntity entity,
  ) async {
    final colors = Theme.of(context).colorScheme;
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final path = entity.path;
    final type = FileSystemEntity.typeSync(path);

    try {
      if (Platform.isLinux) {
        if (type == FileSystemEntityType.directory) {
          final result = await Process.run('xdg-open', [path]);
          if (result.exitCode != 0) {
            throw ProcessException('xdg-open', [
              path,
            ], 'exit ${result.exitCode}');
          }
          return;
        }
        final result = await Process.run('dbus-send', [
          '--session',
          '--dest=org.freedesktop.FileManager1',
          '--type=method_call',
          '/org/freedesktop/FileManager1',
          'org.freedesktop.FileManager1.ShowItems',
          'array:string:file://$path',
          'string:',
        ]);
        if (result.exitCode != 0) {
          final fallbackDir = type == FileSystemEntityType.directory
              ? path
              : File(path).parent.path;
          final fallback = await Process.run('xdg-open', [fallbackDir]);
          if (fallback.exitCode != 0) {
            throw ProcessException('xdg-open', [
              fallbackDir,
            ], 'exit ${fallback.exitCode}');
          }
        }
      } else {
        final targetPath = type == FileSystemEntityType.directory ? path : path;
        final result = await OpenFilex.open(targetPath);
        if (result.type != ResultType.done) {
          scaffoldMessenger.showSnackBar(
            SnackBar(
              content: Text(
                'Não foi possível abrir o local: ${result.message}',
              ),
              backgroundColor: colors.error,
            ),
          );
        }
      }
    } catch (error) {
      scaffoldMessenger.showSnackBar(
        SnackBar(
          content: Text('Erro ao abrir local: $error'),
          backgroundColor: colors.error,
        ),
      );
    }
  }

  Future<void> _showQuickPreview(BuildContext context, String filePath) async {
    final file = File(filePath);
    final fileName = p.basename(filePath);
    final extension = p.extension(filePath).toLowerCase();
    final colors = Theme.of(context).colorScheme;

    Widget body;
    if ({'.png', '.jpg', '.jpeg'}.contains(extension)) {
      body = InteractiveViewer(
        child: Center(child: Image.file(file, fit: BoxFit.contain)),
      );
    } else if ({'.txt', '.log', '.json', '.md', '.csv'}.contains(extension)) {
      try {
        final text = await file.readAsString();
        body = SingleChildScrollView(
          child: SelectableText(
            text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        );
      } catch (error) {
        body = Text('Não foi possível ler o arquivo: $error');
      }
    } else if ({'.mp3', '.wav', '.m4a', '.aac', '.ogg'}.contains(extension)) {
      body = const Center(
        child: Text('Prévia interna de áudio ainda não está disponível.'),
      );
    } else {
      body = const Center(child: Text('Formato sem prévia interna.'));
    }

    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: 'Abrir fora do app',
                onPressed: () async {
                  final result = await OpenFilex.open(filePath);
                  if (result.type != ResultType.done && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(result.message),
                        backgroundColor: colors.error,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.open_in_new),
              ),
            ],
          ),
          body: Padding(padding: const EdgeInsets.all(16), child: body),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('DL ShareIt'),
        actions: [
          IconButton(
            tooltip: 'Help',
            onPressed: _showTutorial,
            icon: const Icon(Icons.help_outline),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: _showSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [colors.surface, colors.surfaceContainerLowest],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _IdentityPanel(
              identity: _identity,
              status: _status,
              copyableError: _copyableError,
              onCopyError: _copyError,
              onRename: _renameDevice,
            ),
            if (_incomingSelectors.isNotEmpty) ...[
              const SizedBox(height: 12),
              _IncomingSelectorBanner(
                selectors: _incomingSelectors.values.toList(),
              ),
            ],
            const SizedBox(height: 20),

            _RecentTransfersSection(
              sessions: _sessions,
              progresses: _progresses,
              peers: _peers,
              receiveDirectoryPath: _receiveDirPath ?? '',
              onFileClick: _openFileOptions,
              onTransferTap: _openTransferLocation,
              onViewAll: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => AllTransfersPage(
                      sessions: _sessions,
                      progresses: _progresses,
                      peers: _peers,
                      receiveDirectoryPath: _receiveDirPath ?? '',
                      onFileClick: _openFileOptions,
                      onTransferTap: _openTransferLocation,
                      onClearHistory: _clearTransferHistory,
                      registerSessionsListener: (listener) {
                        _onSessionsChanged = listener;
                      },
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 20),

            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    _buildHorizontalItem(
                      context,
                      icon: Icons.folder_open,
                      label: 'Files',
                      badge: _files.isEmpty ? null : '${_files.length}',
                      color: colors.primary,
                      onTap: _pickFiles,
                    ),
                    _buildHorizontalItem(
                      context,
                      icon: Icons.chat_bubble_outline,
                      label: 'Message',
                      badge: _textController.text.isEmpty ? null : '1',
                      color: colors.secondary,
                      onTap: () => _showBottomSheet(
                        context,
                        _TextPanelBottomSheet(
                          controller: _textController,
                          busy: _busy,
                          messages: _messageQueue,
                          selectedPeerCount: _selectedPeerIds.length,
                          onSendMessage: _sendToSelected,
                          onDeleteMessage: _deleteMessage,
                          onClearMessages: _messageQueue.isEmpty
                              ? null
                              : () async {
                                  if (await _confirmDestructiveAction(
                                    'Delete messages?',
                                    'This removes all saved messages from this device.',
                                  )) {
                                    await _clearMessages();
                                  }
                                },
                        ),
                      ),
                    ),
                    _buildHorizontalItem(
                      context,
                      icon: Icons.download_done,
                      label: 'Received',
                      badge: null,
                      color: colors.tertiary,
                      onTap: () => _showBottomSheet(
                        context,
                        _ReceivedFilesBottomSheet(
                          receiveDirectoryPath: _receiveDirPath ?? '',
                          onFileClick: _openFileOptions,
                          onDeleteAll: () async {
                            if (await _confirmDestructiveAction(
                              'Delete received files?',
                              'This deletes files saved in the DL ShareIt receive folder.',
                            )) {
                              await _deleteReceivedFiles();
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_files.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: colors.outlineVariant.withValues(alpha: 0.4),
                    width: 1,
                  ),
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Selected Files (${_files.length})',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _files.clear()),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.error,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('Clear All'),
                        ),
                      ],
                    ),
                    const Divider(),
                    const SizedBox(height: 8),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _files.length,
                      itemBuilder: (context, index) {
                        final file = _files[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.insert_drive_file,
                            color: colors.primary,
                          ),
                          title: Text(
                            file.name,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            formatSize(file.size),
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              Icons.delete_outline,
                              color: colors.error,
                            ),
                            onPressed: () =>
                                setState(() => _files.removeAt(index)),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),

            _PeerPanel(
              peers: _peers,
              selectedIds: _selectedPeerIds,
              busy: _busy,
              onToggle: _togglePeer,
              onSend: _sendToSelected,
              onScan: _scan,
              showScanButton: false,
            ),
            const SizedBox(height: 80),
          ],
        ),
      ),
      floatingActionButton: AnimatedScanFAB(
        onPressed: _busy
            ? null
            : (_selectedPeerIds.isNotEmpty &&
                    (_files.isNotEmpty ||
                        _textController.text.trim().isNotEmpty)
                ? _sendToSelected
                : _scan),
        isScanning: _isScanning,
        isSendMode: !_busy &&
            _selectedPeerIds.isNotEmpty &&
            (_files.isNotEmpty || _textController.text.trim().isNotEmpty),
        sendCount: _selectedPeerIds.length,
      ),
      floatingActionButtonLocation: const _OffsetFloatingActionButtonLocation(),
    );
  }

  Widget _buildHorizontalItem(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String? badge,
    required Color color,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Container(
      width: 120,
      height: 140,
      margin: const EdgeInsets.only(right: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.35),
          width: 1,
        ),
        color: colors.surfaceContainerLow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    flex: 7,
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.08),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(15),
                        ),
                      ),
                      child: Center(child: Icon(icon, color: color, size: 48)),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Container(
                      width: double.infinity,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colors.onSurface,
                          fontSize: 13,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              if (badge != null)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      badge,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showBottomSheet(BuildContext context, Widget sheetContent) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => sheetContent,
    );
  }
}

class _OffsetFloatingActionButtonLocation extends FloatingActionButtonLocation {
  const _OffsetFloatingActionButtonLocation();

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final Offset standardOffset = FloatingActionButtonLocation.endFloat
        .getOffset(scaffoldGeometry);
    return Offset(standardOffset.dx - 12, standardOffset.dy - 16);
  }
}

class _RecentTransfersSection extends StatelessWidget {
  const _RecentTransfersSection({
    required this.sessions,
    required this.progresses,
    required this.peers,
    required this.receiveDirectoryPath,
    required this.onFileClick,
    required this.onTransferTap,
    required this.onViewAll,
  });

  final Map<String, PairingSession> sessions;
  final Map<String, TransferProgress?> progresses;
  final List<DiscoveredPeer> peers;
  final String receiveDirectoryPath;
  final void Function(BuildContext context, String path) onFileClick;
  final Future<void> Function(BuildContext context, PairingSession session)
  onTransferTap;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final recentEntries = sessions.entries.toList().reversed.take(5).toList();

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(12),
          bottomRight: Radius.circular(12),
          topRight: Radius.circular(32),
          bottomLeft: Radius.circular(32),
        ),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.4),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.swap_horizontal_circle_outlined,
                    color: colors.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Recent Transfers',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
              if (sessions.isNotEmpty)
                TextButton.icon(
                  onPressed: onViewAll,
                  icon: const Icon(Icons.history, size: 18),
                  label: const Text('Ver Todas'),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.primary,
                    textStyle: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * 0.35).clamp(180.0, double.infinity),
            child: sessions.isEmpty
                ? Center(
                    child: Text(
                      'No recent transfers',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: recentEntries.length,
                    itemBuilder: (context, index) {
                      final entry = recentEntries[index];
                      final peerName =
                          peers
                              .where((p) => p.identity.id == entry.key)
                              .map((p) => p.identity.name)
                              .firstOrNull ??
                          entry.value.remote.name;

                      return _PeerTransferTile(
                        peerName: peerName,
                        session: entry.value,
                        progress: progresses[entry.key],
                        receiveDirectoryPath: receiveDirectoryPath,
                        onFileClick: onFileClick,
                        onTransferTap: onTransferTap,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class AllTransfersPage extends StatefulWidget {
  const AllTransfersPage({
    super.key,
    required this.sessions,
    required this.progresses,
    required this.peers,
    required this.receiveDirectoryPath,
    required this.onFileClick,
    required this.onTransferTap,
    required this.onClearHistory,
    required this.registerSessionsListener,
  });

  final Map<String, PairingSession> sessions;
  final Map<String, TransferProgress?> progresses;
  final List<DiscoveredPeer> peers;
  final String receiveDirectoryPath;
  final void Function(BuildContext context, String path) onFileClick;
  final Future<void> Function(BuildContext context, PairingSession session)
  onTransferTap;
  final Future<void> Function() onClearHistory;
  final ValueChanged<VoidCallback?> registerSessionsListener;

  @override
  State<AllTransfersPage> createState() => _AllTransfersPageState();
}

class _AllTransfersPageState extends State<AllTransfersPage> {
  @override
  void initState() {
    super.initState();
    widget.registerSessionsListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.registerSessionsListener(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final allEntries = widget.sessions.entries.toList().reversed.toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Histórico de Transferências'),
        actions: [
          IconButton(
            tooltip: 'Limpar histórico',
            onPressed: allEntries.isEmpty
                ? null
                : () async {
                    await widget.onClearHistory();
                    if (mounted) setState(() {});
                  },
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [colors.surface, colors.surfaceContainerLowest],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: allEntries.isEmpty
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.swap_horizontal_circle_outlined,
                      size: 64,
                      color: colors.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Nenhuma transferência encontrada',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: allEntries.length,
                itemBuilder: (context, index) {
                  final entry = allEntries[index];
                  final peerName =
                      widget.peers
                          .where((p) => p.identity.id == entry.key)
                          .map((p) => p.identity.name)
                          .firstOrNull ??
                      entry.value.remote.name;

                  return _PeerTransferTile(
                    peerName: peerName,
                    session: entry.value,
                    progress: widget.progresses[entry.key],
                    receiveDirectoryPath: widget.receiveDirectoryPath,
                    onFileClick: widget.onFileClick,
                    onTransferTap: widget.onTransferTap,
                  );
                },
              ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------------

class _IdentityPanel extends StatelessWidget {
  const _IdentityPanel({
    required this.identity,
    required this.status,
    required this.copyableError,
    required this.onCopyError,
    required this.onRename,
  });

  final DeviceIdentity identity;
  final String status;
  final String? copyableError;
  final VoidCallback onCopyError;
  final VoidCallback onRename;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            colors.primaryContainer.withValues(alpha: 0.85),
            colors.secondaryContainer.withValues(alpha: 0.65),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(32),
          bottomRight: Radius.circular(32),
          topRight: Radius.circular(12),
          bottomLeft: Radius.circular(12),
        ),
        border: Border.all(
          color: colors.primary.withValues(alpha: 0.2),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    identity.name,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colors.onPrimaryContainer,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Rename device',
                  onPressed: onRename,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Port ${identity.port}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: colors.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'ID ${identity.shortId}',
              style: TextStyle(
                color: colors.onPrimaryContainer.withValues(alpha: 0.7),
                fontSize: 13,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: copyableError != null
                        ? colors.error
                        : Colors.greenAccent,
                    boxShadow: [
                      BoxShadow(
                        color:
                            (copyableError != null
                                    ? colors.error
                                    : Colors.greenAccent)
                                .withValues(alpha: 0.4),
                        blurRadius: 8,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    status,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onPrimaryContainer.withValues(alpha: 0.9),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (copyableError != null)
                  IconButton.filledTonal(
                    style: IconButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    tooltip: 'Copy error',
                    onPressed: onCopyError,
                    icon: const Icon(Icons.copy, size: 18),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FilePanel extends StatelessWidget {
  const _FilePanel({
    required this.controller,
    required this.files,
    required this.busy,
    required this.onAdd,
    required this.onPick,
    required this.onRemove,
    required this.onFileClick,
  });

  final TextEditingController controller;
  final List<TransferFile> files;
  final bool busy;
  final VoidCallback onAdd;
  final VoidCallback onPick;
  final ValueChanged<TransferFile> onRemove;
  final void Function(BuildContext context, String path) onFileClick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: const StadiumBorder(),
            ),
            onPressed: busy ? null : onPick,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text(
              'Choose files',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'File path',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
                onSubmitted: (_) => onAdd(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              style: IconButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              tooltip: 'Add path',
              onPressed: onAdd,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (files.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 8),
          ListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: files.length,
            itemBuilder: (context, index) {
              final file = files[index];
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
                color: colors.surfaceContainerLow,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  onTap: () => onFileClick(context, file.path),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.insert_drive_file,
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                  title: Text(
                    file.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    formatSize(file.size),
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    onPressed: () => onRemove(file),
                    icon: Icon(Icons.close, color: colors.error),
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _TextPanel extends StatelessWidget {
  const _TextPanel({
    required this.controller,
    required this.busy,
    required this.selectedPeerCount,
    required this.onSendMessage,
  });

  final TextEditingController controller;
  final bool busy;
  final int selectedPeerCount;
  final VoidCallback onSendMessage;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            labelText: 'Text to send',
            hintText: 'Optional — sent along with files',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            alignLabelWithHint: true,
          ),
          maxLines: 3,
          enabled: !busy,
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: busy || controller.text.trim().isEmpty
                ? null
                : onSendMessage,
            icon: const Icon(Icons.send_rounded),
            label: Text(
              selectedPeerCount == 1
                  ? 'Send message'
                  : 'Send message to $selectedPeerCount',
            ),
          ),
        ),
      ],
    );
  }
}

class _CollapsibleSection extends StatefulWidget {
  const _CollapsibleSection({
    required this.title,
    required this.icon,
    required this.child,
    required this.isExpanded,
    required this.onToggle,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final bool isExpanded;
  final VoidCallback onToggle;

  @override
  State<_CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<_CollapsibleSection>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _iconTurns;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 250),
      vsync: this,
    );
    _iconTurns = _controller.drive(
      Tween<double>(
        begin: 0.0,
        end: 0.5,
      ).chain(CurveTween(curve: Curves.fastOutSlowIn)),
    );
    if (widget.isExpanded) {
      _controller.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant _CollapsibleSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isExpanded != oldWidget.isExpanded) {
      if (widget.isExpanded) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: widget.onToggle,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            child: Row(
              children: [
                Icon(widget.icon, color: colors.primary, size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                RotationTransition(
                  turns: _iconTurns,
                  child: Icon(
                    Icons.expand_more,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizeTransition(
          sizeFactor: CurvedAnimation(
            parent: _controller,
            curve: Curves.fastOutSlowIn,
          ),
          axisAlignment: -1.0,
          child: FadeTransition(
            opacity: CurvedAnimation(
              parent: _controller,
              curve: Curves.fastOutSlowIn,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: widget.child,
            ),
          ),
        ),
      ],
    );
  }
}

class _TutorialStep extends StatelessWidget {
  const _TutorialStep({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: colors.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 18, color: colors.onSecondaryContainer),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 4.0),
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ),
        ),
      ],
    );
  }
}

class AnimatedScanButton extends StatefulWidget {
  const AnimatedScanButton({
    super.key,
    required this.onPressed,
    required this.isScanning,
  });

  final VoidCallback? onPressed;
  final bool isScanning;

  @override
  State<AnimatedScanButton> createState() => _AnimatedScanButtonState();
}

class _AnimatedScanButtonState extends State<AnimatedScanButton>
    with TickerProviderStateMixin {
  late AnimationController _rotationController;
  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );

    if (widget.isScanning) {
      _rotationController.repeat();
      _pulseController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedScanButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isScanning) {
      if (!_rotationController.isAnimating) _rotationController.repeat();
      if (!_pulseController.isAnimating) _pulseController.repeat();
    } else {
      _rotationController.stop();
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    _rotationController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            if (widget.isScanning)
              ...List.generate(3, (index) {
                final delay = index * 0.33;
                return AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, child) {
                    double progress = _pulseController.value - delay;
                    if (progress < 0) progress += 1.0;
                    final size = 64 + (progress * 80);
                    final opacity = (1.0 - progress).clamp(0.0, 1.0);
                    return Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colors.primary.withValues(
                            alpha: opacity * 0.5,
                          ),
                          width: 2,
                        ),
                      ),
                    );
                  },
                );
              }),
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              width: widget.isScanning ? 90 : 100,
              height: widget.isScanning ? 90 : 100,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: widget.isScanning
                      ? [colors.primary, colors.tertiary]
                      : [colors.primaryContainer, colors.secondaryContainer],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(widget.isScanning ? 45 : 32),
                  bottomRight: Radius.circular(widget.isScanning ? 45 : 32),
                  topRight: Radius.circular(widget.isScanning ? 45 : 12),
                  bottomLeft: Radius.circular(widget.isScanning ? 45 : 12),
                ),
                boxShadow: [
                  BoxShadow(
                    color: colors.primary.withValues(
                      alpha: widget.isScanning ? 0.35 : 0.1,
                    ),
                    blurRadius: widget.isScanning ? 16 : 8,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: widget.onPressed,
                  customBorder: RoundedRectangleBorder(
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(widget.isScanning ? 45 : 32),
                      bottomRight: Radius.circular(widget.isScanning ? 45 : 32),
                      topRight: Radius.circular(widget.isScanning ? 45 : 12),
                      bottomLeft: Radius.circular(widget.isScanning ? 45 : 12),
                    ),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        RotationTransition(
                          turns: _rotationController,
                          child: Icon(
                            widget.isScanning ? Icons.radar : Icons.wifi_find,
                            color: widget.isScanning
                                ? colors.onPrimary
                                : colors.onPrimaryContainer,
                            size: widget.isScanning ? 32 : 36,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Text(
            widget.isScanning ? 'Procurando Dispositivos...' : 'Escanear Rede',
            key: ValueKey(widget.isScanning),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: colors.primary,
              fontSize: 14,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ],
    );
  }
}

class _PeerPanel extends StatelessWidget {
  const _PeerPanel({
    required this.peers,
    required this.selectedIds,
    required this.busy,
    required this.onToggle,
    required this.onSend,
    required this.onScan,
    this.showScanButton = true,
  });

  final List<DiscoveredPeer> peers;
  final Set<String> selectedIds;
  final bool busy;
  final ValueChanged<DiscoveredPeer> onToggle;
  final VoidCallback onSend;
  final VoidCallback onScan;
  final bool showScanButton;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final selectedCount = selectedIds.length;

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(32),
          bottomRight: Radius.circular(32),
          topRight: Radius.circular(12),
          bottomLeft: Radius.circular(12),
        ),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.4),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.devices, color: colors.primary, size: 24),
                  const SizedBox(width: 8),
                  Text(
                    'Peers',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
              if (selectedCount > 0)
                AnimatedScale(
                  scale: 1.0,
                  duration: const Duration(milliseconds: 200),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.secondary,
                      foregroundColor: colors.onSecondary,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                    onPressed: busy ? null : onSend,
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: Text(
                      'Send to $selectedCount',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
            ],
          ),
          if (showScanButton) ...[
            const SizedBox(height: 20),
            Center(
              child: AnimatedScanButton(
                onPressed: busy ? null : onScan,
                isScanning: busy,
              ),
            ),
          ],
          const SizedBox(height: 20),
          const Divider(),
          const SizedBox(height: 10),
          if (peers.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(
                  'No peers discovered',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: peers.length,
              itemBuilder: (context, index) {
                final peer = peers[index];
                final isSelected = selectedIds.contains(peer.identity.id);

                return AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? colors.primaryContainer.withValues(alpha: 0.25)
                        : colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isSelected ? colors.primary : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    onTap: () => onToggle(peer),
                    leading: CircleAvatar(
                      backgroundColor: isSelected
                          ? colors.primary
                          : colors.secondaryContainer,
                      foregroundColor: isSelected
                          ? colors.onPrimary
                          : colors.onSecondaryContainer,
                      child: const Icon(Icons.devices_other),
                    ),
                    title: Text(
                      peer.identity.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: Text(
                      '${peer.host}:${peer.identity.port} · ${peer.identity.shortId}',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    trailing: Checkbox(
                      value: isSelected,
                      onChanged: busy ? null : (_) => onToggle(peer),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _PeerTransferTile extends StatelessWidget {
  const _PeerTransferTile({
    required this.peerName,
    required this.session,
    required this.progress,
    required this.receiveDirectoryPath,
    required this.onFileClick,
    required this.onTransferTap,
  });

  final String peerName;
  final PairingSession session;
  final TransferProgress? progress;
  final String receiveDirectoryPath;
  final void Function(BuildContext context, String path) onFileClick;
  final Future<void> Function(BuildContext context, PairingSession session)
  onTransferTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final isCompleted = session.state == SessionState.completed;

    final Color statusColor = switch (session.state) {
      SessionState.completed => Colors.green,
      SessionState.error || SessionState.refused => colors.error,
      SessionState.transferring => colors.primary,
      _ => colors.onSurfaceVariant,
    };

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: colors.surfaceContainerLow,
      elevation: 0,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: isCompleted ? () => onTransferTap(context, session) : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            peerName,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _getTransferTypeDescription(session),
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        session.state.name.toUpperCase(),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ],
                ),
                if (session.errorMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    session.errorMessage!,
                    style: TextStyle(color: colors.error, fontSize: 12),
                  ),
                ],
                if (progress != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    progress!.fileName,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress!.fileRatio,
                      minHeight: 4,
                      backgroundColor: colors.surfaceContainerHigh,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Total: ${formatSize(progress!.totalSentBytes)} / ${formatSize(progress!.totalBytes)}',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        '${(progress!.totalRatio * 100).round()}%',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress!.totalRatio,
                      minHeight: 6,
                      backgroundColor: colors.surfaceContainerHigh,
                      valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
                    ),
                  ),
                ],
                if (isCompleted) ...[
                  const SizedBox(height: 12),
                  const Divider(),
                  const SizedBox(height: 6),
                  _buildFilesList(context),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilesList(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isIncoming = session.remote.id == 'sender';

    if (isIncoming) {
      if (receiveDirectoryPath.isEmpty) {
        return const SizedBox.shrink();
      }
      final sessionDirPath = p.join(receiveDirectoryPath, session.id);
      final dir = Directory(sessionDirPath);
      if (!dir.existsSync()) {
        return const Text(
          'No files found in received folder.',
          style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
        );
      }
      final filesList = dir.listSync().whereType<File>().toList();
      if (filesList.isEmpty) {
        return const Text(
          'No files found.',
          style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Received Files (Click to open):',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 11,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: filesList.map((file) {
              final name = p.basename(file.path);
              return ActionChip(
                backgroundColor: colors.primaryContainer.withValues(alpha: 0.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                avatar: Icon(
                  Icons.insert_drive_file,
                  size: 14,
                  color: colors.onPrimaryContainer,
                ),
                label: Text(name, style: const TextStyle(fontSize: 12)),
                onPressed: () => onFileClick(context, file.path),
              );
            }).toList(),
          ),
        ],
      );
    } else {
      final sentFiles = session.files;
      if (sentFiles == null || sentFiles.isEmpty) {
        return const SizedBox.shrink();
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sent Files (Click to open):',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 11,
              color: colors.secondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: sentFiles.map((file) {
              return ActionChip(
                backgroundColor: colors.secondaryContainer.withValues(
                  alpha: 0.5,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                avatar: Icon(
                  Icons.insert_drive_file,
                  size: 14,
                  color: colors.onSecondaryContainer,
                ),
                label: Text(file.name, style: const TextStyle(fontSize: 12)),
                onPressed: () => onFileClick(context, file.path),
              );
            }).toList(),
          ),
        ],
      );
    }
  }

  String _getTransferTypeDescription(PairingSession session) {
    final hasFiles = session.files != null && session.files!.isNotEmpty;
    final hasText = session.text != null && session.text!.isNotEmpty;

    if (hasFiles) {
      if (session.files!.length == 1) {
        return 'Arquivo: ${session.files!.first.name}';
      } else {
        return '${session.files!.length} arquivos';
      }
    } else if (hasText) {
      return 'Mensagem de texto';
    }
    return 'Transferência';
  }
}

class AnimatedScanFAB extends StatefulWidget {
  const AnimatedScanFAB({
    super.key,
    required this.onPressed,
    required this.isScanning,
    this.isSendMode = false,
    this.sendCount = 0,
  });

  final VoidCallback? onPressed;
  final bool isScanning;
  final bool isSendMode;
  final int sendCount;

  @override
  State<AnimatedScanFAB> createState() => _AnimatedScanFABState();
}

class _AnimatedScanFABState extends State<AnimatedScanFAB>
    with TickerProviderStateMixin {
  late AnimationController _rotationController;
  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );

    if (widget.isScanning) {
      _rotationController.repeat();
      _pulseController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedScanFAB oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isScanning) {
      if (!_rotationController.isAnimating) _rotationController.repeat();
      if (!_pulseController.isAnimating) _pulseController.repeat();
    } else {
      _rotationController.stop();
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    _rotationController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isScanning = widget.isScanning;
    final isSendMode = widget.isSendMode;
    final double width = isScanning ? 150.0 : (isSendMode ? 160.0 : 56.0);
    final double height = 56.0;
    final double radius = (isScanning || isSendMode) ? 28.0 : 16.0;

    final Color bgColor = isSendMode
        ? colors.secondary
        : (isScanning ? colors.primary : colors.primaryContainer);
    final Color fgColor = isSendMode
        ? colors.onSecondary
        : (isScanning ? colors.onPrimary : colors.onPrimaryContainer);

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        if (isScanning)
          ...List.generate(2, (index) {
            final delay = index * 0.5;
            return AnimatedBuilder(
              animation: _pulseController,
              builder: (context, child) {
                double progress = _pulseController.value - delay;
                if (progress < 0) progress += 1.0;
                final double scale = 1.0 + (progress * 0.4);
                final double opacity = (1.0 - progress).clamp(0.0, 1.0);
                return Transform.scale(
                  scale: scale,
                  child: Opacity(
                    opacity: opacity,
                    child: Container(
                      width: width,
                      height: height,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(radius),
                        border: Border.all(
                          color: colors.primary.withValues(alpha: 0.5),
                          width: 2.0,
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          }),
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(radius),
            boxShadow: [
              BoxShadow(
                color: (isSendMode ? colors.secondary : colors.primary)
                    .withValues(alpha: isScanning ? 0.35 : 0.15),
                blurRadius: isScanning ? 12 : 6,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onPressed,
              borderRadius: BorderRadius.circular(radius),
              child: Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (isSendMode) ...[
                        Icon(Icons.send_rounded, color: fgColor),
                        const SizedBox(width: 8),
                        Text(
                          'Enviar para ${widget.sendCount}',
                          style: TextStyle(
                            color: fgColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ] else ...[
                        RotationTransition(
                          turns: _rotationController,
                          child: Icon(
                            isScanning ? Icons.radar : Icons.wifi_find,
                            color: fgColor,
                          ),
                        ),
                        if (isScanning) ...[
                          const SizedBox(width: 8),
                          Text(
                            'Scanning...',
                            style: TextStyle(
                              color: fgColor,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Bottom Sheets
// ---------------------------------------------------------------------------

class _SettingsBottomSheet extends StatefulWidget {
  const _SettingsBottomSheet({
    required this.themeEngine,
    required this.selectedFilesCount,
    required this.messagesCount,
    required this.transfersCount,
    required this.onClearSelectedFiles,
    required this.onClearMessages,
    required this.onDeleteReceivedFiles,
    required this.onClearTransferHistory,
  });

  final ThemeEngine themeEngine;
  final int selectedFilesCount;
  final int messagesCount;
  final int transfersCount;
  final VoidCallback? onClearSelectedFiles;
  final Future<void> Function()? onClearMessages;
  final Future<void> Function() onDeleteReceivedFiles;
  final Future<void> Function()? onClearTransferHistory;

  @override
  State<_SettingsBottomSheet> createState() => _SettingsBottomSheetState();
}

class _SettingsBottomSheetState extends State<_SettingsBottomSheet> {
  PackageInfo? _packageInfo;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _packageInfo = info);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return ListenableBuilder(
      listenable: widget.themeEngine,
      builder: (context, _) {
        final themeMode = widget.themeEngine.themeMode;
        final useDynamicColor = widget.themeEngine.useDynamicColor;
        final colorTheme = widget.themeEngine.colorTheme;

        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.settings_outlined),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Configurações',
                          style:
                              Theme.of(context).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Tema',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      segments: const [
                        ButtonSegment(
                          value: ThemeMode.system,
                          icon: Icon(Icons.brightness_auto_outlined),
                          label: Text('Sistema'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          icon: Icon(Icons.light_mode_outlined),
                          label: Text('Claro'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          icon: Icon(Icons.dark_mode_outlined),
                          label: Text('Escuro'),
                        ),
                      ],
                      selected: {themeMode},
                      onSelectionChanged: (selection) =>
                          widget.themeEngine.setThemeMode(selection.single),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.color_lens_outlined),
                    title: const Text('Cores do papel de parede'),
                    value: useDynamicColor,
                    onChanged: (_) => widget.themeEngine.toggleDynamicColor(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Paleta de cores',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (useDynamicColor)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Usada quando cores do papel de parede não estão disponíveis.',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 50,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: appThemePresets.length,
                      itemBuilder: (context, index) {
                        final preset = appThemePresets[index];
                        final isSelected = colorTheme == preset.id;
                        return Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Tooltip(
                            message: preset.name,
                            child: GestureDetector(
                              key: ValueKey('theme_preset_${preset.id}'),
                              onTap: () {
                                widget.themeEngine.setColorTheme(preset.id);
                                if (widget.themeEngine.useDynamicColor) {
                                  widget.themeEngine.toggleDynamicColor();
                                }
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? preset.darkSeed
                                      : preset.lightSeed,
                                  border: Border.all(
                                    color: isSelected
                                        ? Theme.of(
                                            context,
                                          ).colorScheme.onSurface
                                        : Colors.transparent,
                                    width: 3,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.1,
                                      ),
                                      blurRadius: 4,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: isSelected
                                    ? Icon(
                                        Icons.check,
                                        color: Colors.white.withValues(
                                          alpha: 0.9,
                                        ),
                                        shadows: const [
                                          Shadow(
                                            blurRadius: 4,
                                            color: Colors.black45,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const Divider(height: 32),
                  Text(
                    'Apagar',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _SettingsAction(
                    icon: Icons.chat_bubble_outline,
                    title: 'Mensagens',
                    subtitle: '${widget.messagesCount} salva(s)',
                    onPressed: widget.onClearMessages == null
                        ? null
                        : () async {
                            await widget.onClearMessages!();
                            if (!context.mounted) return;
                            Navigator.pop(context);
                          },
                  ),
                  _SettingsAction(
                    icon: Icons.attach_file,
                    title: 'Arquivos selecionados',
                    subtitle: '${widget.selectedFilesCount} na fila de envio',
                    onPressed: widget.onClearSelectedFiles == null
                        ? null
                        : () {
                            widget.onClearSelectedFiles!();
                            Navigator.pop(context);
                          },
                  ),
                  _SettingsAction(
                    icon: Icons.download_done,
                    title: 'Arquivos recebidos',
                    subtitle: 'Remove arquivos da pasta de recebimento',
                    onPressed: () async {
                      await widget.onDeleteReceivedFiles();
                      if (!context.mounted) return;
                      Navigator.pop(context);
                    },
                  ),
                  _SettingsAction(
                    icon: Icons.history,
                    title: 'Histórico',
                    subtitle: '${widget.transfersCount} transferência(s)',
                    onPressed: widget.onClearTransferHistory == null
                        ? null
                        : () async {
                            await widget.onClearTransferHistory!();
                            if (!context.mounted) return;
                            Navigator.pop(context);
                          },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Arquivos recebidos apagados aqui não são recuperados pelo app.',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const Divider(height: 32),
                  Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Versão ${_packageInfo?.version ?? '—'}',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SettingsAction extends StatelessWidget {
  const _SettingsAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: IconButton(
        tooltip: 'Apagar $title',
        icon: const Icon(Icons.delete_outline),
        onPressed: onPressed,
      ),
    );
  }
}

class _ThemeBottomSheet extends StatefulWidget {
  const _ThemeBottomSheet({
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<_ThemeBottomSheet> createState() => _ThemeBottomSheetState();
}

class _ThemeBottomSheetState extends State<_ThemeBottomSheet> {
  late ThemeMode _themeMode;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.themeMode;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Escolher tema',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildThemeOption(
            context,
            mode: ThemeMode.system,
            title: 'Padrão do sistema',
            icon: Icons.brightness_auto_outlined,
          ),
          _buildThemeOption(
            context,
            mode: ThemeMode.light,
            title: 'Tema claro',
            icon: Icons.light_mode_outlined,
          ),
          _buildThemeOption(
            context,
            mode: ThemeMode.dark,
            title: 'Tema escuro',
            icon: Icons.dark_mode_outlined,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildThemeOption(
    BuildContext context, {
    required ThemeMode mode,
    required String title,
    required IconData icon,
  }) {
    final colors = Theme.of(context).colorScheme;
    final isSelected = _themeMode == mode;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      color: isSelected
          ? colors.primaryContainer.withValues(alpha: 0.3)
          : colors.surfaceContainerLow,
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onTap: () {
          setState(() {
            _themeMode = mode;
          });
          widget.onThemeModeChanged(mode);
        },
        leading: Icon(
          icon,
          color: isSelected ? colors.primary : colors.onSurfaceVariant,
        ),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? colors.primary : colors.onSurface,
          ),
        ),
        trailing: isSelected
            ? Icon(Icons.check_circle_rounded, color: colors.primary)
            : null,
      ),
    );
  }
}

class _FilePanelBottomSheet extends StatefulWidget {
  const _FilePanelBottomSheet({
    required this.controller,
    required this.files,
    required this.busy,
    required this.onAdd,
    required this.onPick,
    required this.onRemove,
    required this.onFileClick,
  });

  final TextEditingController controller;
  final List<TransferFile> files;
  final bool busy;
  final VoidCallback onAdd;
  final Future<void> Function() onPick;
  final ValueChanged<TransferFile> onRemove;
  final void Function(BuildContext context, String path) onFileClick;

  @override
  State<_FilePanelBottomSheet> createState() => _FilePanelBottomSheetState();
}

class _FilePanelBottomSheetState extends State<_FilePanelBottomSheet> {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Files',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _FilePanel(
            controller: widget.controller,
            files: widget.files,
            busy: widget.busy,
            onAdd: () {
              widget.onAdd();
              setState(() {});
            },
            onPick: () async {
              await widget.onPick();
              setState(() {});
            },
            onRemove: (file) {
              widget.onRemove(file);
              setState(() {});
            },
            onFileClick: widget.onFileClick,
          ),
        ],
      ),
    );
  }
}

class _TextPanelBottomSheet extends StatefulWidget {
  const _TextPanelBottomSheet({
    required this.controller,
    required this.busy,
    required this.messages,
    required this.selectedPeerCount,
    required this.onSendMessage,
    required this.onDeleteMessage,
    required this.onClearMessages,
  });

  final TextEditingController controller;
  final bool busy;
  final List<MessageRecord> messages;
  final int selectedPeerCount;
  final VoidCallback onSendMessage;
  final ValueChanged<MessageRecord> onDeleteMessage;
  final Future<void> Function()? onClearMessages;

  @override
  State<_TextPanelBottomSheet> createState() => _TextPanelBottomSheetState();
}

class _TextPanelBottomSheetState extends State<_TextPanelBottomSheet> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Message',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _TextPanel(
            controller: widget.controller,
            busy: widget.busy,
            selectedPeerCount: widget.selectedPeerCount,
            onSendMessage: () {
              Navigator.pop(context);
              widget.onSendMessage();
            },
          ),
          const SizedBox(height: 20),
          _MessageQueue(
            messages: widget.messages,
            onDeleteMessage: widget.onDeleteMessage,
            onClearMessages: widget.onClearMessages,
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _MessageQueue extends StatelessWidget {
  const _MessageQueue({
    required this.messages,
    required this.onDeleteMessage,
    required this.onClearMessages,
  });

  final List<MessageRecord> messages;
  final ValueChanged<MessageRecord> onDeleteMessage;
  final Future<void> Function()? onClearMessages;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.35,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.forum_outlined, color: colors.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Previous messages',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: onClearMessages,
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (messages.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No messages received yet',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: messages.length,
                itemBuilder: (context, index) {
                  final message = messages[index];
                  return Card(
                    elevation: 0,
                    color: colors.surfaceContainerLow,
                    child: ListTile(
                      leading: Icon(
                        Icons.chat_bubble_outline,
                        color: colors.secondary,
                      ),
                      title: Text(
                        message.senderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: SelectableText(message.text),
                      trailing: IconButton(
                        tooltip: 'Delete message',
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () => onDeleteMessage(message),
                      ),
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: message.text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Message copied')),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _PeerPanelBottomSheet extends StatefulWidget {
  const _PeerPanelBottomSheet({
    required this.peers,
    required this.selectedIds,
    required this.busy,
    required this.onToggle,
    required this.onSend,
    required this.onRegisterListener,
  });

  final List<DiscoveredPeer> peers;
  final Set<String> selectedIds;
  final bool busy;
  final ValueChanged<DiscoveredPeer> onToggle;
  final VoidCallback onSend;
  final ValueChanged<VoidCallback?> onRegisterListener;

  @override
  State<_PeerPanelBottomSheet> createState() => _PeerPanelBottomSheetState();
}

class _PeerPanelBottomSheetState extends State<_PeerPanelBottomSheet> {
  @override
  void initState() {
    super.initState();
    widget.onRegisterListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.onRegisterListener(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Peers',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _PeerPanel(
            peers: widget.peers,
            selectedIds: widget.selectedIds,
            busy: widget.busy,
            onToggle: (peer) {
              widget.onToggle(peer);
              setState(() {});
            },
            onSend: widget.onSend,
            onScan: () {},
            showScanButton: false,
          ),
        ],
      ),
    );
  }
}

class _ReceivedFilesBottomSheet extends StatefulWidget {
  const _ReceivedFilesBottomSheet({
    required this.receiveDirectoryPath,
    required this.onFileClick,
    required this.onDeleteAll,
  });

  final String receiveDirectoryPath;
  final void Function(BuildContext context, String path) onFileClick;
  final Future<void> Function() onDeleteAll;

  @override
  State<_ReceivedFilesBottomSheet> createState() =>
      _ReceivedFilesBottomSheetState();
}

class _ReceivedFilesBottomSheetState extends State<_ReceivedFilesBottomSheet> {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Received Files',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                tooltip: 'Delete received files',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await widget.onDeleteAll();
                  if (mounted) setState(() {});
                },
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.5,
            ),
            child: SingleChildScrollView(
              child: _ReceivedFilesPanel(
                receiveDirectoryPath: widget.receiveDirectoryPath,
                onFileClick: widget.onFileClick,
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _ReceivedFilesPanel extends StatelessWidget {
  const _ReceivedFilesPanel({
    required this.receiveDirectoryPath,
    required this.onFileClick,
  });

  final String receiveDirectoryPath;
  final void Function(BuildContext context, String path) onFileClick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (receiveDirectoryPath.isEmpty) {
      return const Center(child: Text('No directory set'));
    }
    final dir = Directory(receiveDirectoryPath);
    if (!dir.existsSync()) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24.0),
          child: Text(
            'No files received yet.',
            style: TextStyle(fontStyle: FontStyle.italic),
          ),
        ),
      );
    }

    List<File> filesList = [];
    try {
      final entities = dir.listSync(recursive: true);
      filesList = entities.whereType<File>().toList();
    } catch (_) {}

    if (filesList.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24.0),
          child: Text(
            'No files received yet.',
            style: TextStyle(fontStyle: FontStyle.italic),
          ),
        ),
      );
    }

    // Sort files by last modified date descending
    filesList.sort((a, b) {
      try {
        return b.lastModifiedSync().compareTo(a.lastModifiedSync());
      } catch (_) {
        return 0;
      }
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: filesList.length,
          itemBuilder: (context, index) {
            final file = filesList[index];
            final name = p.basename(file.path);
            int size = 0;
            try {
              size = file.lengthSync();
            } catch (_) {}
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              color: colors.surfaceContainerLow,
              elevation: 0,
              child: ListTile(
                onTap: () => onFileClick(context, file.path),
                leading: Icon(Icons.download_done, color: colors.primary),
                title: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  formatSize(size),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _IncomingSelectorBanner extends StatelessWidget {
  const _IncomingSelectorBanner({required this.selectors});

  final List<DeviceIdentity> selectors;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final names = selectors.map((s) => s.name).join(', ');
    final label = selectors.length == 1
        ? '${selectors.first.name} quer enviar para você'
        : '${selectors.length} dispositivos querem enviar para você';

    return Container(
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colors.secondary.withValues(alpha: 0.4),
          width: 1,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.secondary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.wifi_tethering,
              color: colors.secondary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colors.onSecondaryContainer,
                  ),
                ),
                if (selectors.length > 1)
                  Text(
                    names,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSecondaryContainer.withValues(alpha: 0.8),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

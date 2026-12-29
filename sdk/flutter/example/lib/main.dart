import 'package:ekyc_sdk/ekyc_sdk.dart';
import 'package:flutter/material.dart';

void main() {
  runApp(const EkycDemoApp());
}

class EkycDemoApp extends StatelessWidget {
  const EkycDemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'eKYC Flutter Demo',
      theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true),
      home: const VerificationHomePage(),
    );
  }
}

class VerificationHomePage extends StatefulWidget {
  const VerificationHomePage({super.key});

  @override
  State<VerificationHomePage> createState() => _VerificationHomePageState();
}

class _VerificationHomePageState extends State<VerificationHomePage> {
  final _apiUrlCtrl = TextEditingController(text: 'http://localhost:8080');
  final _sessionIdCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _projectCtrl = TextEditingController();
  final _teamIdCtrl = TextEditingController();

  EkycWorkflow _workflow = EkycWorkflow.ktpSelfie;
  EkycLocale _locale = EkycLocale.idID;
  String _resultText = '';
  bool _busy = false;

  @override
  void dispose() {
    _apiUrlCtrl.dispose();
    _sessionIdCtrl.dispose();
    _tokenCtrl.dispose();
    _projectCtrl.dispose();
    _teamIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _launchVerification() async {
    setState(() {
      _busy = true;
      _resultText = '';
    });
    try {
      final projectNumber = int.tryParse(_projectCtrl.text.trim());
      final teamId = _teamIdCtrl.text.trim();
      final result = await EkycSdk.startVerification(
        EkycConfig(
          apiBaseUrl: _apiUrlCtrl.text,
          sessionId: _sessionIdCtrl.text,
          sessionToken: _tokenCtrl.text,
          workflow: _workflow,
          locale: _locale,
          playIntegrityCloudProjectNumber: projectNumber,
          appAttestTeamId: teamId.isEmpty ? null : teamId,
        ),
      );
      if (!mounted) return;
      setState(() {
        _resultText = switch (result) {
          EkycSubmitted(:final sessionId, :final status) =>
            'Submitted: $sessionId ($status)',
          EkycCancelled(:final sessionId) => 'Cancelled: $sessionId',
          EkycFailed(:final message) => 'Failed: $message',
        };
      });
    } on Object catch (err) {
      if (!mounted) return;
      setState(() => _resultText = 'Error: $err');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('eKYC Flutter Demo')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _apiUrlCtrl,
            decoration: const InputDecoration(labelText: 'API Base URL'),
          ),
          TextField(
            controller: _sessionIdCtrl,
            decoration: const InputDecoration(labelText: 'Session ID (ses_...)'),
          ),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Session Token'),
          ),
          DropdownButtonFormField<EkycWorkflow>(
            value: _workflow,
            decoration: const InputDecoration(labelText: 'Workflow'),
            items: EkycWorkflow.values
                .map((wf) => DropdownMenuItem(value: wf, child: Text(wf.wireName)))
                .toList(),
            onChanged: (value) {
              if (value != null) setState(() => _workflow = value);
            },
          ),
          DropdownButtonFormField<EkycLocale>(
            value: _locale,
            decoration: const InputDecoration(labelText: 'Locale'),
            items: EkycLocale.values
                .map((loc) => DropdownMenuItem(value: loc, child: Text(loc.tag)))
                .toList(),
            onChanged: (value) {
              if (value != null) setState(() => _locale = value);
            },
          ),
          TextField(
            controller: _projectCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Play Integrity Cloud Project Number (Android, optional)',
            ),
          ),
          TextField(
            controller: _teamIdCtrl,
            decoration: const InputDecoration(
              labelText: 'Apple Team ID (iOS, optional)',
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _launchVerification,
            child: Text(_busy ? 'Launching...' : 'Start eKYC Verification'),
          ),
          if (_resultText.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(_resultText),
          ],
        ],
      ),
    );
  }
}

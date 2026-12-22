import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_session.dart';
import 'name_input_screen.dart';

class CreateGroupScreen extends StatefulWidget {
  const CreateGroupScreen({super.key});

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  final _nameCtrl = TextEditingController();
  final _nameFocus = FocusNode();
  bool _isCreating = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = _generateCode();
    // Курсор сразу в конец поля
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _nameCtrl.selection =
          TextSelection.collapsed(offset: _nameCtrl.text.length);
      _nameFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  String _generateCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = mathRandom();
    return String.fromCharCodes(
      List.generate(4, (i) => chars.codeUnitAt(rnd.nextInt(chars.length))),
    );
  }

  // Простой генератор без импорта dart:math (используем DateTime как сид)
  _Random mathRandom() => _Random(DateTime.now().microsecondsSinceEpoch);

  Future<void> _copyToClipboard() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: name));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Название скопировано в буфер обмена')),
    );
  }

  Future<void> _shareGroup() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final text =
        'Присоединяйся к группе «$name» в приложении «Коллективная охота»!\nНазвание группы: $name';
    try {
      await Share.share(text);
    } catch (e) {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Не удалось открыть меню. Текст скопирован — вставьте его в мессенджер.')),
      );
    }
  }

  Future<void> _createGroup() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Введите название группы')),
      );
      return;
    }

    setState(() => _isCreating = true);

    try {
      final response = await Supabase.instance.client
          .from('groups')
          .insert({
            'code': name,
          })
          .select()
          .single();

      final groupId = response['id'] as String;
      await AppSession.saveGroupInfo(groupId, name);

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => NameInputScreen(groupId: groupId, groupCode: name),
        ),
      );
    } on PostgrestException catch (e) {
      if (!mounted) return;
      final msg = e.code == '23505'
          ? 'Такое название уже занято. Измените его.'
          : 'Ошибка создания группы: ${e.message}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: Colors.red),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка создания группы: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isCreating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Создать группу')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Название группы',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _nameCtrl,
                    focusNode: _nameFocus,
                    maxLength: 20,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      hintText: 'Название или код',
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(20),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.copy, color: Colors.blue),
                  tooltip: 'Скопировать',
                  onPressed: _copyToClipboard,
                ),
                IconButton(
                  icon: const Icon(Icons.share, color: Colors.green),
                  tooltip: 'Поделиться',
                  onPressed: _shareGroup,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Передайте это название напарникам для подключения. Можно оставить сгенерированный код или ввести своё название.',
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            const Spacer(),
            FilledButton(
              onPressed: _isCreating ? null : _createGroup,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child: _isCreating
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Создать группу', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

// Минимальный генератор случайных чисел (mulberry32), чтобы не тянуть dart:math
class _Random {
  int _state;
  _Random(this._state);
  int nextInt(int max) {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _state;
    t = (t ^ (t >> 15)) * (t | 1);
    t &= 0xFFFFFFFF;
    t = (t ^ (t + (t >> 7))) * (t | 61);
    t &= 0xFFFFFFFF;
    t = t ^ (t >> 14);
    return t % max;
  }
}

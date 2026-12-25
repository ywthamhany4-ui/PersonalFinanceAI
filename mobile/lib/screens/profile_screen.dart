import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../core/profile/local_profile_photo_store.dart';
import '../core/profile/profile_photo_validation.dart';
import '../providers/auth_provider.dart';
import '../widgets/local_profile_avatar.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _picker = ImagePicker();
  bool _busy = false;
  String? _error;

  Future<void> _selectPhoto(ImageSource source) async {
    final uid = context.read<AuthProvider>().currentUser?.uid;
    if (uid == null || _busy) return;
    final store = context.read<LocalProfilePhotoStore>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final image = await _picker.pickImage(
        source: source,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 82,
      );
      if (image == null || !mounted) return;
      if (await image.length() > maxProfilePhotoBytes) {
        if (mounted) setState(() => _error = 'الحد الأقصى للصورة 5 ميجابايت.');
        return;
      }
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      if (profilePhotoContentType(bytes) == null) {
        setState(() => _error =
            'استخدم صورة JPEG أو PNG أو WebP بحجم لا يتجاوز 5 ميجابايت.');
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('معاينة الصورة'),
          content: Image.memory(bytes, height: 220, fit: BoxFit.contain),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('حفظ على الجهاز')),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          context.read<AuthProvider>().currentUser?.uid != uid) {
        return;
      }
      await store.save(uid, bytes);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم حفظ الصورة على الجهاز')));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'تعذر حفظ الصورة على الجهاز. حاول مجددًا.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removePhoto() async {
    final uid = context.read<AuthProvider>().currentUser?.uid;
    if (uid == null || _busy) return;
    final store = context.read<LocalProfilePhotoStore>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إزالة الصورة من الجهاز؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('إزالة')),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        context.read<AuthProvider>().currentUser?.uid != uid) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await store.remove(uid);
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر إزالة الصورة من الجهاز.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().currentUser;
    return Scaffold(
      appBar: AppBar(
          title: const Text('حسابي',
              style: TextStyle(fontWeight: FontWeight.bold))),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Center(child: LocalProfileAvatar(uid: user?.uid)),
        const SizedBox(height: 10),
        Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
          OutlinedButton.icon(
            onPressed: _busy || user == null
                ? null
                : () => _selectPhoto(ImageSource.gallery),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('المعرض'),
          ),
          OutlinedButton.icon(
            onPressed: _busy || user == null
                ? null
                : () => _selectPhoto(ImageSource.camera),
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('الكاميرا'),
          ),
          if (user != null)
            TextButton(
                onPressed: _busy ? null : _removePhoto,
                child: const Text('إزالة الصورة')),
        ]),
        if (_busy) const Center(child: CircularProgressIndicator()),
        if (_error != null)
          Text(_error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.redAccent)),
        const SizedBox(height: 8),
        Center(
            child: Text(user?.displayName ?? user?.email ?? 'حساب المستخدم',
                style: const TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 18))),
        const SizedBox(height: 24),
        const ListTile(
            leading: Icon(Icons.language),
            title: Text('اللغة'),
            subtitle: Text('العربية')),
        const ListTile(
            leading: Icon(Icons.currency_exchange),
            title: Text('العملة'),
            subtitle: Text('الجنيه المصري (EGP)')),
        const ListTile(
            leading: Icon(Icons.privacy_tip_outlined),
            title: Text('الخصوصية والأمان')),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => context.read<AuthProvider>().signOut(),
          icon: const Icon(Icons.logout),
          label: const Text('تسجيل الخروج'),
        ),
      ]),
    );
  }
}

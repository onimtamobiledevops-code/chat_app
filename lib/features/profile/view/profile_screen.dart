import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../../shared/widgets/crop_photo_screen.dart';
import '../../auth/providers/auth_provider.dart';

/// The user's name, about text and photo (MOBILE_INTEGRATION §6). Profile
/// photos aren't end-to-end encrypted.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  late final _user = ref.read(authProvider).value?.user;
  late final _name = TextEditingController(
    text: _user?.name == _user?.id ? '' : _user?.name,
  );
  late final _about = TextEditingController(text: _user?.about ?? '');
  bool _saving = false;
  bool _uploading = false;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  void _show(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save() async {
    final user = ref.read(authProvider).value?.user;
    final name = _name.text.trim();
    final about = _about.text.trim();
    if (user == null) return;
    if (name.isEmpty) return _show('Enter your name.');
    setState(() => _saving = true);
    try {
      final updated = await ref
          .read(profileRepositoryProvider)
          .update(name: name, about: about);
      ref.read(authProvider.notifier).updateUser(updated);
      if (!mounted) return;
      _show('Profile saved');
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) _show(e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// As on WhatsApp: a new photo from the camera or the phone's photos,
  /// cropped to the round window, then uploaded.
  Future<void> _changePhoto() async {
    final source = await choosePhotoSource(context);
    if (source == null || !mounted) return;
    final notifier = ref.read(authProvider.notifier);
    // The camera and the photo picker take the app to the background:
    // don't lock.
    final XFile? picked;
    try {
      picked = await notifier.keepUnlockedWhile(
        () => ImagePicker().pickImage(
          source: source == PhotoSource.camera
              ? ImageSource.camera
              : ImageSource.gallery,
          preferredCameraDevice: CameraDevice.front,
          // Room to zoom in on, before it's cropped down.
          maxWidth: 2048,
          maxHeight: 2048,
          imageQuality: 95,
        ),
      );
    } on PlatformException catch (e) {
      if (!mounted) return;
      return _show(
        e.code == 'camera_access_denied'
            ? 'Allow ChatWBee to use the camera in your phone\'s Settings.'
            : e.code == 'photo_access_denied'
            ? 'Allow ChatWBee to see your photos in your phone\'s Settings.'
            : e.message ?? "The photo couldn't be taken.",
      );
    }
    if (picked == null || !mounted) return;
    final Uint8List bytes;
    try {
      bytes = await picked.readAsBytes();
    } on Object catch (e) {
      if (mounted) _show(e.toString());
      return;
    }
    if (!mounted) return;
    final cropped = await CropPhotoScreen.open(context, bytes);
    if (cropped == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final url = await ref
          .read(profileRepositoryProvider)
          .uploadAvatar(cropped, fileName: 'avatar.jpg');
      final user = ref.read(authProvider).value?.user;
      if (user != null && url != null) {
        notifier.updateUser(user.copyWith(photoUrl: url));
      }
    } catch (e) {
      if (mounted) _show(e.toString());
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).value?.user;
    if (user == null) return const Scaffold();

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Center(
            child: Stack(
              children: [
                Avatar(
                  user: user,
                  size: 112,
                  showOnline: false,
                  previewOnTap: true,
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: IconButton.filled(
                    tooltip: 'Change photo',
                    onPressed: _uploading ? null : _changePhoto,
                    icon: _uploading
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.photo_camera_rounded),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Your photo is visible to everyone on ChatWBee.',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext, fontSize: 12),
          ),
          const SizedBox(height: 28),
          TextField(
            controller: _name,
            enabled: !_saving,
            maxLength: 50,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _about,
            enabled: !_saving,
            maxLength: 140,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'About',
              prefixIcon: Icon(Icons.info_outline_rounded),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.phone_outlined),
            title: const Text('Phone'),
            subtitle: Text(user.id),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: _saving
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                  )
                : const Text('Save'),
          ),
        ],
      ),
    );
  }
}

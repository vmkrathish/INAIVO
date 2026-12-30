import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart' hide PickedFile;
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';

/// A profile photo may be at most 1 MB (the server enforces the same limit for the `user_avatar` purpose).
const kPhotoMaxBytes = 1024 * 1024;

/// Takes a picture with the camera (selfie) or picks one from the gallery. Null when the person cancels.
/// The picture is scaled to at most 1024 px so a phone photo fits the 1 MB limit. A provider so tests can replace it.
final photoPickerProvider = Provider<Future<PickedFile?> Function(bool camera)>((ref) => (camera) async {
  final x = await ImagePicker().pickImage(source: camera ? ImageSource.camera : ImageSource.gallery, maxWidth: 1024, maxHeight: 1024, imageQuality: 85, preferredCameraDevice: CameraDevice.front);
  if (x == null) return null;
  final bytes = await x.readAsBytes(), mime = sniffMime(bytes) ?? 'application/octet-stream';
  return PickedFile('profile-photo.${mime == 'image/png' ? 'png' : mime == 'image/webp' ? 'webp' : 'jpg'}', mime, bytes);
});

/// "Profile photo": change (camera or gallery) or remove. Only the person's own photo is ever touched (PUT/DELETE /auth/me/photo).
class ProfilePhotoCard extends ConsumerStatefulWidget {
  const ProfilePhotoCard({super.key});
  @override ConsumerState<ProfilePhotoCard> createState() => _ProfilePhotoState();
}
class _ProfilePhotoState extends ConsumerState<ProfilePhotoCard> {
  bool _busy = false;

  Future<void> _afterChange(String? oldId) async {
    ref.read(pictureLinksProvider).forget();   // never show the replaced picture again
    ref.invalidate(fileUrlProvider);
    final fresh = AuthUser.fromJson(await ref.read(apiProvider).map('/auth/me'));
    ref.read(sessionProvider.notifier).updateUser(fresh);
  }

  Future<void> _change(bool camera) async {
    final x = await ref.read(photoPickerProvider)(camera);
    if (x == null) return;   // cancelled: nothing changes
    final problem = imageProblem(x, maxBytes: kPhotoMaxBytes);
    if (problem != null) { if (mounted) notify(context, problem, error: true); return; }
    setState(() => _busy = true);
    try {
      final api = ref.read(apiProvider), old = ref.read(authUserProvider)?.avatarFileId;
      final id = await uploadFile(api, 'user_avatar', x, storage: ref.read(storageDioProvider));
      await api.put('/auth/me/photo', {'fileId': id});
      await _afterChange(old);
      if (mounted) notify(context, 'Your photo was updated.');
    } catch (e) { if (mounted) notify(context, 'Your photo was not changed. ${failureText(e)}', error: true); }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _remove() async {
    setState(() => _busy = true);
    try {
      final old = ref.read(authUserProvider)?.avatarFileId;
      await ref.read(apiProvider).delete('/auth/me/photo');
      await _afterChange(old);
      if (mounted) notify(context, 'Your photo was removed.');
    } catch (e) { if (mounted) notify(context, 'Your photo was not removed. ${failureText(e)}', error: true); }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authUserProvider), id = user?.avatarFileId;
    return SectionCard(title: 'Profile photo', subtitle: 'Shown next to your name in the header. Only you and agency staff can see it.', icon: Icons.account_circle_outlined, accent: InaivoColors.forest,
      child: SizedBox(width: double.infinity, child: Column(children: [
      Container(padding: const EdgeInsets.all(4), decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: InaivoColors.line)),
        child: Container(key: const ValueKey('profile-photo'), width: 92, height: 92, clipBehavior: Clip.antiAlias, decoration: const BoxDecoration(shape: BoxShape.circle, color: InaivoColors.forestTint),
          child: id != null ? StoredImage(viewable: true, fileId: id, name: user?.fullName ?? 'Profile photo', size: 92, round: true) : Center(child: Text(initialsOf(user?.fullName ?? ''), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: InaivoColors.forest))))),
      const SizedBox(height: 14),
      Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 8, children: [
        OutlinedButton.icon(key: const Key('photo-camera'), onPressed: _busy ? null : () => _change(true), icon: const Icon(Icons.photo_camera_outlined, size: 18), label: const Text('Take photo')),
        OutlinedButton.icon(key: const Key('photo-gallery'), onPressed: _busy ? null : () => _change(false), icon: const Icon(Icons.photo_library_outlined, size: 18), label: const Text('Choose photo')),
        if (id != null) TextButton(key: const Key('photo-remove'), onPressed: _busy ? null : _remove, child: const Text('Remove')),
        if (_busy) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      ]),
    ])));
  }
}

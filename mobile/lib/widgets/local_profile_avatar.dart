import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/profile/local_profile_photo_store.dart';

class LocalProfileAvatar extends StatelessWidget {
  const LocalProfileAvatar({super.key, required this.uid, this.radius = 46});
  final String? uid;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LocalProfilePhotoStore>();
    Widget fallback() =>
        CircleAvatar(radius: radius, child: Icon(Icons.person, size: radius));
    if (uid == null) return fallback();
    return FutureBuilder<Uint8List?>(
      key: ValueKey(uid),
      future: () async {
        final file = await store.photo(uid!);
        return file == null ? null : await file.readAsBytes();
      }(),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) return fallback();
        return ClipOval(
          child: Image.memory(bytes,
              width: radius * 2,
              height: radius * 2,
              fit: BoxFit.cover,
              // Replacements use the same filename.
              cacheWidth:
                  (radius * 2 * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, __, ___) => fallback()),
        );
      },
    );
  }
}

// Copyright 2026 Dennis Logghe
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'package:flutter/material.dart';

import '../models/hitl.dart';
import '../theme/app_tokens.dart';

const _thumbnailWidth = 160.0;
const _thumbnailHeight = 120.0;

// A long description scrolls below the large picture instead of pushing it out.
const _dialogTextHeight = 120.0;
const _unavailableText = 'This picture cannot be shown.';

// One picture under a decision-form row: small, with its caption and
// description, and opened large by a tap. It is shown only, never edited.
class DecisionPictureTile extends StatelessWidget {
  const DecisionPictureTile({super.key, required this.picture});

  final DecisionPicture picture;

  @override
  Widget build(BuildContext context) {
    final canOpen = picture.url != null;
    return SizedBox(
      width: _thumbnailWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: canOpen,
            label: canOpen
                ? 'Open the picture large: ${picture.caption}'
                : null,
            child: InkWell(
              onTap: canOpen ? () => _openLarge(context) : null,
              child: Container(
                width: _thumbnailWidth,
                height: _thumbnailHeight,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: context.tokens.colors.raised,
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: AppRadius.badgeRadius,
                ),
                child: _PictureImage(
                  picture: picture,
                  fit: BoxFit.cover,
                  // Twice the tile, so a wide picture cropped to it stays sharp.
                  cacheWidth:
                      (_thumbnailWidth *
                              2 *
                              MediaQuery.devicePixelRatioOf(context))
                          .round(),
                ),
              ),
            ),
          ),
          _PictureText(picture: picture),
        ],
      ),
    );
  }

  Future<void> _openLarge(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => DecisionPictureDialog(picture: picture),
  );
}

// The picture as large as the window allows, with pinch and scroll zoom.
class DecisionPictureDialog extends StatelessWidget {
  const DecisionPictureDialog({super.key, required this.picture});

  final DecisionPicture picture;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(AppSpacing.lg),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: InteractiveViewer(
                child: _PictureImage(picture: picture, fit: BoxFit.contain),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _dialogTextHeight),
              child: SingleChildScrollView(
                child: _PictureText(picture: picture),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PictureText extends StatelessWidget {
  const _PictureText({required this.picture});

  final DecisionPicture picture;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (picture.caption.isNotEmpty)
            Text(picture.caption, style: textTheme.labelMedium),
          if (picture.description.isNotEmpty)
            Text(
              picture.description,
              style: textTheme.bodySmall?.copyWith(
                color: context.tokens.colors.textMuted,
              ),
            ),
        ],
      ),
    );
  }
}

class _PictureImage extends StatelessWidget {
  const _PictureImage({
    required this.picture,
    required this.fit,
    this.cacheWidth,
  });

  final DecisionPicture picture;
  final BoxFit fit;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final url = picture.url;
    if (url == null) {
      return const _PictureNotice(_unavailableText);
    }
    return Image.network(
      url,
      fit: fit,
      cacheWidth: cacheWidth,
      // A web browser refuses the bytes of a host that sends no CORS header; an
      // HTML image element still shows them.
      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
          frame == null && !wasSynchronouslyLoaded
          ? const _PictureNotice('Loading the picture…')
          : child,
      errorBuilder: (context, error, stackTrace) =>
          const _PictureNotice(_unavailableText),
    );
  }
}

class _PictureNotice extends StatelessWidget {
  const _PictureNotice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.tokens.colors.textMuted),
      ),
    ),
  );
}

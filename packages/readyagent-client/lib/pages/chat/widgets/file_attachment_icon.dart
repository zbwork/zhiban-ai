import 'package:readyagent_client/config/client_assets.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 与 zhirong-web [ICON_SIZES] / [FileAttachmentIcon] 一致的尺寸。
enum FileAttachmentIconSize {
  sm(16),
  md(24),
  lg(32),
  xl(46);

  const FileAttachmentIconSize(this.pixels);
  final double pixels;
}

/// 从文件名解析扩展名（与 zhirong-web [getFileExtension] 行为一致）。
String fileAttachmentExtension(String fileName) {
  if (fileName.isEmpty) return '';
  final lastDot = fileName.lastIndexOf('.');
  if (lastDot == -1 || lastDot == fileName.length - 1) return '';
  return fileName.substring(lastDot + 1).toLowerCase().trim();
}

/// 同一份扩展名映射用于附件图标和输入框里的类型说明。
enum AttachmentFileKind {
  document('文档', 'doc'),
  pdf('PDF', 'pdf'),
  text('文本', 'txt'),
  spreadsheet('电子表格', 'xls'),
  csv('电子表格', 'csv'),
  presentation('演示文稿', 'ppt'),
  archive('压缩包', 'zip'),
  image('图片', 'png', CupertinoIcons.photo_fill),
  jpeg('图片', 'jpg', CupertinoIcons.photo_fill),
  gif('图片', 'gif', CupertinoIcons.photo_fill),
  webpage('网页', 'html'),
  video('视频', 'video'),
  audio('音频', null, CupertinoIcons.music_note_2),
  code('代码', null, CupertinoIcons.chevron_left_slash_chevron_right),
  other('文件', null, CupertinoIcons.doc);

  const AttachmentFileKind(this.label, this.assetName, [this.icon]);
  final String label;
  final String? assetName;
  final IconData? icon;

  static AttachmentFileKind fromExtension(String extension) =>
      switch (extension) {
        'doc' || 'docx' || 'rtf' || 'odt' => document,
        'pdf' => pdf,
        'txt' || 'md' || 'log' || 'json' || 'xml' || 'yaml' || 'yml' => text,
        'xls' || 'xlsx' || 'ods' => spreadsheet,
        'csv' || 'tsv' => csv,
        'ppt' || 'pptx' || 'odp' => presentation,
        'zip' || 'rar' || '7z' || 'tar' || 'gz' || 'bz2' || 'xz' => archive,
        'jpg' || 'jpeg' => jpeg,
        'gif' => gif,
        'png' ||
        'webp' ||
        'bmp' ||
        'heic' ||
        'heif' ||
        'avif' ||
        'ico' ||
        'svg' ||
        'tif' ||
        'tiff' =>
          image,
        'html' || 'htm' => webpage,
        'mp4' ||
        'mov' ||
        'avi' ||
        'mkv' ||
        'webm' ||
        'm4v' ||
        'mpg' ||
        'mpeg' ||
        'wmv' =>
          video,
        'mp3' ||
        'wav' ||
        'm4a' ||
        'aac' ||
        'flac' ||
        'ogg' ||
        'oga' ||
        'opus' ||
        'aif' ||
        'aiff' ||
        'wma' ||
        'amr' =>
          audio,
        'py' ||
        'js' ||
        'jsx' ||
        'ts' ||
        'tsx' ||
        'dart' ||
        'css' ||
        'sh' ||
        'go' ||
        'rs' ||
        'java' ||
        'swift' ||
        'c' ||
        'cpp' ||
        'sql' =>
          code,
        _ => other,
      };

  String? get assetPath =>
      assetName == null ? null : 'assets/images/filesIcon/$assetName.svg';
}

String? fileAttachmentIconAsset(String extension) =>
    AttachmentFileKind.fromExtension(extension).assetPath;

class FileAttachmentIcon extends StatelessWidget {
  const FileAttachmentIcon({
    super.key,
    required this.fileName,
    this.size = FileAttachmentIconSize.md,
    this.fallbackIconColor,
    this.customDimension,
  });

  final String fileName;
  final FileAttachmentIconSize size;
  final Color? fallbackIconColor;

  /// 不在 [FileAttachmentIconSize] 几档里、单个调用点需要的一次性尺寸，
  /// 传了就覆盖 [size]，不动共享枚举(枚举跟 zhirong-web ICON_SIZES 对齐,
  /// 不为单个调用点改)。
  final double? customDimension;

  @override
  Widget build(BuildContext context) {
    final ext = fileAttachmentExtension(fileName);
    final dim = customDimension ?? size.pixels;

    final kind = AttachmentFileKind.fromExtension(ext);
    final asset = kind.assetPath;
    if (kind.icon != null || asset == null) {
      final color = switch (kind) {
        AttachmentFileKind.audio =>
          CupertinoDynamicColor.resolve(CupertinoColors.systemPurple, context),
        AttachmentFileKind.other => fallbackIconColor ??
            CupertinoDynamicColor.resolve(CupertinoColors.systemGrey, context),
        _ => CupertinoTheme.of(context).primaryColor,
      };
      return Icon(kind.icon, size: dim, color: color);
    }

    return SvgPicture.asset(
      package: ClientAssets.packageName,
      asset,
      width: dim,
      height: dim,
      fit: BoxFit.contain,
    );
  }
}

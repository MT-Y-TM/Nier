/// 订阅流量与到期信息，解析自 HTTP 响应头 `subscription-userinfo`
/// （与 Clash Party / Clash Verge 保持一致）。
///
/// 常见格式：`upload=123456; download=654321; total=10737418240; expire=1798761600`
class SubscriptionUserInfo {
  const SubscriptionUserInfo({
    this.upload = 0,
    this.download = 0,
    this.total = 0,
    this.expire,
  });

  final int upload;
  final int download;
  final int total;

  /// 到期时间（Unix 秒级时间戳）；0 或 null 表示长期/未知。
  final int? expire;

  int get used => (upload + download).clamp(0, 1 << 62);

  int get remaining => total > 0 ? (total - used).clamp(0, total) : 0;

  bool get hasQuota => total > 0;

  /// 剩余流量比例（0.0 ~ 1.0）。
  double get remainingRatio =>
      total > 0 ? (remaining / total).clamp(0.0, 1.0) : 0.0;

  /// 已用流量比例（0.0 ~ 1.0）。
  double get usedRatio => total > 0 ? (used / total).clamp(0.0, 1.0) : 0.0;

  DateTime? get expireDate => (expire != null && expire! > 0)
      ? DateTime.fromMillisecondsSinceEpoch(expire! * 1000)
      : null;

  String? get expireDateLabel {
    final date = expireDate;
    if (date == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }

  /// 从 `subscription-userinfo` 响应头解析流量信息；无有效字段时返回 null。
  static SubscriptionUserInfo? parse(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    int? upload;
    int? download;
    int? total;
    int? expire;

    for (final part in header.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final key = part.substring(0, idx).trim().toLowerCase();
      final rawVal = part.substring(idx + 1).trim();
      final value = num.tryParse(rawVal)?.round();
      if (value == null) continue;
      switch (key) {
        case 'upload':
          upload = value;
          break;
        case 'download':
          download = value;
          break;
        case 'total':
          total = value;
          break;
        case 'expire':
          expire = value;
          break;
      }
    }

    if (upload == null && download == null && total == null && expire == null) {
      return null;
    }
    return SubscriptionUserInfo(
      upload: (upload ?? 0).clamp(0, 1 << 62),
      download: (download ?? 0).clamp(0, 1 << 62),
      total: (total ?? 0).clamp(0, 1 << 62),
      expire: (expire != null && expire > 0) ? expire : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'upload': upload,
        'download': download,
        'total': total,
        if (expire != null) 'expire': expire,
      };

  static SubscriptionUserInfo? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final total = (map['total'] as num?)?.toInt() ?? 0;
    final upload = (map['upload'] as num?)?.toInt() ?? 0;
    final download = (map['download'] as num?)?.toInt() ?? 0;
    final expire = (map['expire'] as num?)?.toInt();
    if (total <= 0 && upload <= 0 && download <= 0 && (expire == null || expire <= 0)) {
      return null;
    }
    return SubscriptionUserInfo(
      upload: upload.clamp(0, 1 << 62),
      download: download.clamp(0, 1 << 62),
      total: total.clamp(0, 1 << 62),
      expire: (expire != null && expire > 0) ? expire : null,
    );
  }
}

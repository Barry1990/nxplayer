String formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds.clamp(0, 8640000);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;

  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
}

String formatRuntimeMinutes(Duration? duration) {
  if (duration == null || duration.inSeconds <= 0) return '';
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  if (hours > 0 && minutes > 0) return '$hours小时 $minutes分钟';
  if (hours > 0) return '$hours小时';
  return '$minutes分钟';
}

String formatBitrate(int? bitrate) {
  if (bitrate == null || bitrate <= 0) return '';
  final mbps = bitrate / 1000000;
  if (mbps >= 1) return '${mbps.toStringAsFixed(1)} Mbps';
  final kbps = bitrate / 1000;
  return '${kbps.toStringAsFixed(0)} kbps';
}

String formatBytes(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  return '${(bytes / mb).toStringAsFixed(0)} MB';
}

int durationToTicks(Duration duration) => duration.inMicroseconds * 10;

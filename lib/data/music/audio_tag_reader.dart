import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/music/music_source.dart';

/// 从音频文件内嵌标签解析出的元数据（仅补齐缺失字段）。
class AudioTagData {
  String? title;
  String? artist;
  String? albumArtist;
  String? album;
  int? trackNo;
  int? discNo;
  int? year;
  String? genre;
  String? lyrics;
  int? durationMs;
  int? bitrate;
  int? sampleRate;
  int? bitDepth;
  int? channels;
  Uint8List? coverBytes;

  bool get hasAny =>
      title != null ||
      artist != null ||
      albumArtist != null ||
      album != null ||
      trackNo != null ||
      discNo != null ||
      year != null ||
      genre != null ||
      lyrics != null ||
      durationMs != null ||
      bitrate != null ||
      sampleRate != null ||
      bitDepth != null ||
      channels != null ||
      coverBytes != null;
}

int _u16le(Uint8List b, int p) => b[p] | (b[p + 1] << 8);
int _u24be(Uint8List b, int p) => (b[p] << 16) | (b[p + 1] << 8) | b[p + 2];
int _u32le(Uint8List b, int p) =>
    b[p] | (b[p + 1] << 8) | (b[p + 2] << 16) | (b[p + 3] << 24);
int _u32be(Uint8List b, int p) =>
    (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3];
int _u64be(Uint8List b, int p) =>
    (_u32be(b, p) << 32) | _u32be(b, p + 4);
int _syncsafe(Uint8List b, int p) =>
    ((b[p] & 0x7F) << 21) |
    ((b[p + 1] & 0x7F) << 14) |
    ((b[p + 2] & 0x7F) << 7) |
    (b[p + 3] & 0x7F);

String _ascii(Uint8List b, int start, int length) {
  final end = math.min(b.length, start + length);
  if (start >= end) return '';
  return String.fromCharCodes(Uint8List.sublistView(b, start, end));
}

String _utf8Text(Uint8List b, int start, int end) {
  if (start >= end) return '';
  var s = utf8.decode(
    Uint8List.sublistView(b, start, end),
    allowMalformed: true,
  );
  s = s.replaceAll('\u0000', '').trim();
  return s;
}

String _decodeUtf16(Uint8List bytes, {required bool defaultLittleEndian}) {
  var little = defaultLittleEndian;
  var start = 0;
  if (bytes.length >= 2) {
    if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
      little = true;
      start = 2;
    } else if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
      little = false;
      start = 2;
    }
  }
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    final unit = little
        ? bytes[i] | (bytes[i + 1] << 8)
        : (bytes[i] << 8) | bytes[i + 1];
    if (unit == 0) continue;
    units.add(unit);
  }
  return String.fromCharCodes(units);
}

String _decodeEncoded(int encoding, Uint8List bytes) {
  var end = bytes.length;
  while (end > 0 && bytes[end - 1] == 0) {
    end -= 1;
  }
  if (end == 0) return '';
  final data = Uint8List.sublistView(bytes, 0, end);
  switch (encoding) {
    case 0:
      return latin1.decode(data, allowInvalid: true).trim();
    case 1:
      return _decodeUtf16(data, defaultLittleEndian: true).trim();
    case 2:
      return _decodeUtf16(data, defaultLittleEndian: false).trim();
    case 3:
      return utf8.decode(data, allowMalformed: true).trim();
    default:
      return utf8.decode(data, allowMalformed: true).trim();
  }
}

int? _parseIntPrefix(String? value) {
  if (value == null) return null;
  final m = RegExp(r'\d+').firstMatch(value);
  if (m == null) return null;
  return int.tryParse(m.group(0)!);
}

int? _parseYear(String? value) {
  if (value == null) return null;
  final m = RegExp(r'(19|20)\d{2}').firstMatch(value);
  if (m == null) return null;
  return int.tryParse(m.group(0)!);
}

int? _findImageStart(Uint8List bytes, int from) {
  for (var i = from; i + 3 < bytes.length; i++) {
    if (bytes[i] == 0xFF && bytes[i + 1] == 0xD8 && bytes[i + 2] == 0xFF) {
      return i;
    }
    if (bytes[i] == 0x89 &&
        bytes[i + 1] == 0x50 &&
        bytes[i + 2] == 0x4E &&
        bytes[i + 3] == 0x47) {
      return i;
    }
  }
  return null;
}

/// 通过 Range 读取音频文件开头的内嵌标签（ID3v2/v1、FLAC、MP4、WAV）。
class AudioTagReader {
  final MusicSource source;
  final int fsId;
  final String format;
  final int fileSize;

  AudioTagReader({
    required this.source,
    required this.fsId,
    required this.format,
    required this.fileSize,
  });

  late final _RangeReader _reader = _RangeReader(
    source: source,
    fsId: fsId,
    fileSize: fileSize,
  );

  Future<AudioTagData> read() async {
    final tag = AudioTagData();
    final fmt = format.toUpperCase();
    try {
      switch (fmt) {
        case 'MP3':
          await _readMp3(tag);
        case 'FLAC':
          await _readFlac(tag);
        case 'WAV':
        case 'WAVE':
          await _readWav(tag);
        case 'M4A':
        case 'ALAC':
        case 'MP4':
          await _readMp4(tag);
        default:
          // OGG / WMA / APE 等暂不解析内嵌标签，交给刮削补齐
          break;
      }
    } catch (_) {
      // 标签解析失败视为无内嵌标签
    }
    if (tag.bitrate == null &&
        tag.durationMs != null &&
        tag.durationMs! > 0 &&
        fileSize > 0) {
      tag.bitrate = (fileSize * 8 * 1000 / tag.durationMs!).round();
    }
    return tag;
  }

  // -------------------------------------------------------------------------
  // MP3
  // -------------------------------------------------------------------------

  Future<void> _readMp3(AudioTagData tag) async {
    var audioOffset = 0;
    if (fileSize >= 10) {
      final head = await _reader.read(0, 10);
      if (head.length >= 10 && _ascii(head, 0, 3) == 'ID3') {
        final size = _syncsafe(head, 6);
        audioOffset = 10 + size;
        if (size > 0) {
          final tagBytes = await _reader.read(
            0,
            math.min(10 + size, 6 * 1024 * 1024),
          );
          _parseId3v2(tagBytes, tag);
        }
      }
    }
    // ID3v1 兜底
    if (fileSize >= 128) {
      final tail = await _reader.read(fileSize - 128, 128);
      if (tail.length >= 128 && _ascii(tail, 0, 3) == 'TAG') {
        final title = _ascii(tail, 3, 30).replaceAll('\u0000', '').trim();
        final artist = _ascii(tail, 33, 30).replaceAll('\u0000', '').trim();
        final album = _ascii(tail, 63, 30).replaceAll('\u0000', '').trim();
        final year = _ascii(tail, 93, 4).trim();
        if ((tag.title == null || tag.title!.isEmpty) && title.isNotEmpty) {
          tag.title = title;
        }
        if ((tag.artist == null || tag.artist!.isEmpty) && artist.isNotEmpty) {
          tag.artist = artist;
        }
        if ((tag.album == null || tag.album!.isEmpty) && album.isNotEmpty) {
          tag.album = album;
        }
        tag.year ??= _parseYear(year);
      }
    }
    if (tag.bitrate == null || tag.sampleRate == null || tag.channels == null) {
      await _probeMp3Frame(tag, audioOffset);
    }
  }

  Future<void> _probeMp3Frame(AudioTagData tag, int audioOffset) async {
    if (audioOffset >= fileSize) return;
    final bytes = await _reader.read(audioOffset, 8192);
    if (bytes.length < 4) return;
    for (var i = 0; i + 3 < bytes.length; i++) {
      if (bytes[i] != 0xFF || (bytes[i + 1] & 0xE0) != 0xE0) continue;
      final b1 = bytes[i + 1];
      final b2 = bytes[i + 2];
      final b3 = bytes[i + 3];
      final versionBits = (b1 >> 3) & 0x03;
      final layerBits = (b1 >> 1) & 0x03;
      final bitrateIdx = (b2 >> 4) & 0x0F;
      final sampleIdx = (b2 >> 2) & 0x03;
      if (versionBits == 1 ||
          layerBits == 0 ||
          bitrateIdx == 0 ||
          bitrateIdx == 15 ||
          sampleIdx == 3) {
        continue;
      }
      final isMpeg1 = versionBits == 3;
      const bitrateV1L1 = [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 0];
      const bitrateV1L2 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 0];
      const bitrateV1L3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0];
      const bitrateV2L1 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256, 0];
      const bitrateV2L23 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0];
      final int kbps;
      if (isMpeg1) {
        kbps = layerBits == 3
            ? bitrateV1L1[bitrateIdx]
            : (layerBits == 2 ? bitrateV1L2[bitrateIdx] : bitrateV1L3[bitrateIdx]);
      } else {
        kbps = layerBits == 3
            ? bitrateV2L1[bitrateIdx]
            : bitrateV2L23[bitrateIdx];
      }
      if (kbps <= 0) continue;
      const srV1 = [44100, 48000, 32000];
      const srV2 = [22050, 24000, 16000];
      const srV25 = [11025, 12000, 8000];
      final sampleRate = versionBits == 3
          ? srV1[sampleIdx]
          : (versionBits == 2 ? srV2[sampleIdx] : srV25[sampleIdx]);
      tag.bitrate ??= kbps * 1000;
      tag.sampleRate ??= sampleRate;
      tag.channels ??= ((b3 >> 6) & 0x03) == 3 ? 1 : 2;
      if (tag.durationMs == null && fileSize > 0) {
        tag.durationMs = (fileSize * 8 * 1000 / tag.bitrate!).round();
      }
      return;
    }
  }

  // -------------------------------------------------------------------------
  // ID3v2
  // -------------------------------------------------------------------------

  void _parseId3v2(Uint8List data, AudioTagData tag) {
    if (data.length < 10 || _ascii(data, 0, 3) != 'ID3') return;
    final major = data[3];
    final flags = data[5];
    final tagSize = _syncsafe(data, 6);
    var pos = 10;
    if ((flags & 0x40) != 0 && pos + 4 <= data.length) {
      if (major == 4) {
        final extSize = _syncsafe(data, pos);
        pos += extSize > 0 ? extSize : 6;
      } else {
        final extSize = _u32be(data, pos);
        pos += 4 + extSize;
      }
    }
    final end = math.min(data.length, 10 + tagSize);
    var guard = 0;
    while (pos + 6 <= end && guard < 512) {
      guard += 1;
      final String id;
      final int frameSize;
      var headerSize = 10;
      if (major == 2) {
        id = _ascii(data, pos, 3);
        frameSize = _u24be(data, pos + 3);
        headerSize = 6;
      } else {
        id = _ascii(data, pos, 4);
        frameSize = major == 4
            ? _syncsafe(data, pos + 4)
            : _u32be(data, pos + 4);
      }
      if (id.isEmpty || id.codeUnitAt(0) == 0) break;
      if (!RegExp(r'^[A-Z0-9]{3,4}$').hasMatch(id)) break;
      if (frameSize <= 0 || pos + headerSize + frameSize > end) break;
      final payload = Uint8List.sublistView(
        data,
        pos + headerSize,
        pos + headerSize + frameSize,
      );
      _handleId3Frame(id, payload, tag);
      pos += headerSize + frameSize;
    }
  }

  void _handleId3Frame(String id, Uint8List payload, AudioTagData tag) {
    String? text() {
      if (payload.isEmpty) return null;
      final value = _decodeEncoded(payload[0], Uint8List.sublistView(payload, 1));
      if (value.isEmpty) return null;
      return value.replaceAll('\u0000', ' / ').trim();
    }

    String? firstText() {
      if (payload.isEmpty) return null;
      final value = _decodeEncoded(payload[0], Uint8List.sublistView(payload, 1));
      final parts = value.split('\u0000');
      for (final p in parts) {
        final t = p.trim();
        if (t.isNotEmpty) return t;
      }
      return null;
    }

    switch (id) {
      case 'TIT2':
      case 'TT2':
        tag.title ??= firstText();
      case 'TPE1':
      case 'TP1':
        tag.artist ??= text();
      case 'TPE2':
      case 'TP2':
        tag.albumArtist ??= firstText();
      case 'TALB':
      case 'TAL':
        tag.album ??= firstText();
      case 'TRCK':
      case 'TRK':
        tag.trackNo ??= _parseIntPrefix(firstText());
      case 'TPOS':
      case 'TPA':
        tag.discNo ??= _parseIntPrefix(firstText());
      case 'TYER':
      case 'TYE':
      case 'TDRC':
        tag.year ??= _parseYear(firstText());
      case 'TCON':
      case 'TCO':
        final raw = firstText();
        if (raw != null) {
          final m = RegExp(r'\((\d+)\)').firstMatch(raw);
          tag.genre ??=
              m != null ? _id3GenreName(int.tryParse(m.group(1)!) ?? -1) : raw;
        }
      case 'USLT':
      case 'ULT':
        final lyric = _extractId3Lyrics(payload);
        if (lyric != null && lyric.trim().isNotEmpty) {
          tag.lyrics ??= lyric.trim();
        }
      case 'APIC':
      case 'PIC':
        if (tag.coverBytes == null) {
          final cover = _extractId3Picture(payload, isV22: id == 'PIC');
          if (cover != null && cover.isNotEmpty) tag.coverBytes = cover;
        }
      default:
        break;
    }
  }

  String? _extractId3Lyrics(Uint8List payload) {
    if (payload.length < 5) return null;
    final encoding = payload[0];
    var pos = 4; // encoding(1) + language(3)
    if (encoding == 1 || encoding == 2) {
      while (pos + 1 < payload.length) {
        if (payload[pos] == 0 && payload[pos + 1] == 0) {
          pos += 2;
          break;
        }
        pos += 2;
      }
    } else {
      while (pos < payload.length && payload[pos] != 0) {
        pos += 1;
      }
      if (pos < payload.length) pos += 1;
    }
    if (pos >= payload.length) return null;
    return _decodeEncoded(encoding, Uint8List.sublistView(payload, pos));
  }

  Uint8List? _extractId3Picture(Uint8List payload, {required bool isV22}) {
    if (payload.length < 6) return null;
    final encoding = payload[0];
    var pos = 1;
    if (isV22) {
      pos += 3; // image format
    } else {
      while (pos < payload.length && payload[pos] != 0) {
        pos += 1;
      }
      if (pos >= payload.length) return null;
      pos += 1; // mime terminator
    }
    if (pos >= payload.length) return null;
    pos += 1; // picture type
    if (encoding == 1 || encoding == 2) {
      while (pos + 1 < payload.length) {
        if (payload[pos] == 0 && payload[pos + 1] == 0) {
          pos += 2;
          break;
        }
        pos += 2;
      }
    } else {
      while (pos < payload.length && payload[pos] != 0) {
        pos += 1;
      }
      if (pos < payload.length) pos += 1;
    }
    if (pos >= payload.length) return null;
    final imageStart = _findImageStart(payload, pos) ?? pos;
    return Uint8List.sublistView(payload, imageStart);
  }

  String _id3GenreName(int index) {
    const genres = [
      'Blues', 'Classic Rock', 'Country', 'Dance', 'Disco', 'Funk', 'Grunge',
      'Hip-Hop', 'Jazz', 'Metal', 'New Age', 'Oldies', 'Other', 'Pop', 'R&B',
      'Rap', 'Reggae', 'Rock', 'Techno', 'Industrial', 'Alternative', 'Ska',
      'Death Metal', 'Pranks', 'Soundtrack', 'Euro-Techno', 'Ambient',
      'Trip-Hop', 'Vocal', 'Jazz+Funk', 'Fusion', 'Trance', 'Classical',
      'Instrumental', 'Acid', 'House', 'Game', 'Sound Clip', 'Gospel', 'Noise',
      'AlternRock', 'Bass', 'Soul', 'Punk', 'Space', 'Meditative',
      'Instrumental Pop', 'Instrumental Rock', 'Ethnic', 'Gothic', 'Darkwave',
      'Techno-Industrial', 'Electronic', 'Pop-Folk', 'Eurodance', 'Dream',
      'Southern Rock', 'Comedy', 'Cult', 'Gangsta', 'Top 40', 'Christian Rap',
      'Pop/Funk', 'Jungle', 'Native American', 'Cabaret', 'New Wave',
      'Psychadelic', 'Rave', 'Showtunes', 'Trailer', 'Lo-Fi', 'Tribal',
      'Acid Punk', 'Acid Jazz', 'Polka', 'Retro', 'Musical', 'Rock & Roll',
      'Hard Rock',
    ];
    if (index >= 0 && index < genres.length) return genres[index];
    return '未知';
  }

  // -------------------------------------------------------------------------
  // FLAC
  // -------------------------------------------------------------------------

  Future<void> _readFlac(AudioTagData tag) async {
    if (fileSize < 8) return;
    final magic = await _reader.read(0, 4);
    if (magic.length < 4 || _ascii(magic, 0, 4) != 'fLaC') return;
    var pos = 4;
    var guard = 0;
    while (pos + 4 <= fileSize && guard < 64) {
      guard += 1;
      final hdr = await _reader.read(pos, 4);
      if (hdr.length < 4) break;
      final b0 = hdr[0];
      final isLast = (b0 & 0x80) != 0;
      final type = b0 & 0x7F;
      final length = _u24be(hdr, 1);
      pos += 4;
      if (type == 0 && length >= 34) {
        final info = await _reader.read(pos, 34);
        if (info.length >= 34) {
          final sampleRate =
              ((info[10] & 0x0F) << 12) |
              (info[11] << 4) |
              ((info[12] & 0xF0) >> 4);
          final channels = ((info[12] >> 1) & 0x07) + 1;
          final bitDepth = (((info[12] & 0x01) << 4) | ((info[13] & 0xF0) >> 4)) + 1;
          final totalSamples =
              ((info[13] & 0x0F) << 32) |
              (info[14] << 24) |
              (info[15] << 16) |
              (info[16] << 8) |
              info[17];
          if (sampleRate > 0) {
            tag.sampleRate ??= sampleRate;
            tag.channels ??= channels;
            tag.bitDepth ??= bitDepth;
            if (totalSamples > 0) {
              tag.durationMs ??= (totalSamples * 1000 / sampleRate).round();
            }
          }
        }
      } else if (type == 4 && length > 8 && length <= 2 * 1024 * 1024) {
        final block = await _reader.read(pos, length);
        if (block.length >= 8) _parseVorbisComment(block, tag);
      } else if (type == 6 &&
          length > 32 &&
          length <= 8 * 1024 * 1024 &&
          tag.coverBytes == null) {
        final block = await _reader.read(pos, length);
        _parseFlacPicture(block, tag);
      }
      pos += length;
      if (isLast) break;
    }
  }

  void _parseVorbisComment(Uint8List bytes, AudioTagData tag) {
    var pos = 0;
    if (pos + 4 > bytes.length) return;
    final vendorLen = _u32le(bytes, pos);
    pos += 4 + vendorLen;
    if (pos + 4 > bytes.length) return;
    final count = _u32le(bytes, pos);
    pos += 4;
    if (count < 0 || count > 4096) return;
    for (var i = 0; i < count && pos + 4 <= bytes.length; i++) {
      final len = _u32le(bytes, pos);
      pos += 4;
      if (len < 0 || pos + len > bytes.length) break;
      final entry = _utf8Text(bytes, pos, pos + len);
      pos += len;
      final eq = entry.indexOf('=');
      if (eq <= 0) continue;
      final key = entry.substring(0, eq).trim().toUpperCase();
      final value = entry.substring(eq + 1).trim();
      if (value.isEmpty) continue;
      switch (key) {
        case 'TITLE':
          tag.title ??= value;
        case 'ARTIST':
          tag.artist ??= value;
        case 'ALBUMARTIST':
        case 'ALBUM ARTIST':
          tag.albumArtist ??= value;
        case 'ALBUM':
          tag.album ??= value;
        case 'TRACKNUMBER':
          tag.trackNo ??= _parseIntPrefix(value);
        case 'DISCNUMBER':
          tag.discNo ??= _parseIntPrefix(value);
        case 'DATE':
        case 'YEAR':
          tag.year ??= _parseYear(value);
        case 'GENRE':
          tag.genre ??= value;
        case 'LYRICS':
        case 'UNSYNCEDLYRICS':
          tag.lyrics ??= value.replaceAll(r'\n', '\n');
        default:
          break;
      }
    }
  }

  void _parseFlacPicture(Uint8List bytes, AudioTagData tag) {
    var pos = 0;
    if (pos + 4 > bytes.length) return;
    pos += 4; // picture type
    if (pos + 4 > bytes.length) return;
    final mimeLen = _u32be(bytes, pos);
    pos += 4 + mimeLen;
    if (pos + 4 > bytes.length) return;
    final descLen = _u32be(bytes, pos);
    pos += 4 + descLen;
    pos += 16; // width/height/depth/colors
    if (pos + 4 > bytes.length) return;
    final dataLen = _u32be(bytes, pos);
    pos += 4;
    if (dataLen <= 0 || pos + dataLen > bytes.length) {
      final rest = bytes.length - pos;
      if (rest > 0) tag.coverBytes ??= Uint8List.sublistView(bytes, pos);
      return;
    }
    tag.coverBytes ??= Uint8List.sublistView(bytes, pos, pos + dataLen);
  }

  // -------------------------------------------------------------------------
  // WAV
  // -------------------------------------------------------------------------

  Future<void> _readWav(AudioTagData tag) async {
    if (fileSize < 12) return;
    final header = await _reader.read(0, 12);
    if (header.length < 12 || _ascii(header, 0, 4) != 'RIFF') return;
    if (_ascii(header, 8, 4) != 'WAVE') return;
    var pos = 12;
    int? dataSize;
    int? byteRate;
    var guard = 0;
    while (pos + 8 <= fileSize && guard < 128) {
      guard += 1;
      final chunkHeader = await _reader.read(pos, 8);
      if (chunkHeader.length < 8) break;
      final id = _ascii(chunkHeader, 0, 4);
      final size = _u32le(chunkHeader, 4);
      final payloadStart = pos + 8;
      if (id == 'fmt ' && size >= 16) {
        final fmt = await _reader.read(payloadStart, math.min(size, 64));
        if (fmt.length >= 16) {
          final channels = _u16le(fmt, 2);
          final sampleRate = _u32le(fmt, 4);
          byteRate = _u32le(fmt, 8);
          final bits = _u16le(fmt, 14);
          tag.channels ??= channels;
          tag.sampleRate ??= sampleRate;
          tag.bitDepth ??= bits;
          if (byteRate > 0) tag.bitrate ??= byteRate * 8;
        }
      } else if (id == 'LIST' && size > 4 && size <= 4 * 1024 * 1024) {
        final payload = await _reader.read(payloadStart, size);
        _parseRiffList(payload, tag);
      } else if ((id == 'id3 ' || id == 'ID3 ') && size > 10 && size <= 6 * 1024 * 1024) {
        final payload = await _reader.read(payloadStart, size);
        if (payload.length >= 10 && _ascii(payload, 0, 3) == 'ID3') {
          _parseId3v2(payload, tag);
        }
      } else if (id == 'data') {
        dataSize = size;
      }
      if (size < 0) break;
      pos = payloadStart + size + (size.isOdd ? 1 : 0);
    }
    if (tag.durationMs == null &&
        dataSize != null &&
        byteRate != null &&
        byteRate > 0) {
      tag.durationMs = (dataSize * 1000 / byteRate).round();
    }
  }

  void _parseRiffList(Uint8List payload, AudioTagData tag) {
    if (payload.length < 4 || _ascii(payload, 0, 4) != 'INFO') return;
    var pos = 4;
    while (pos + 8 <= payload.length) {
      final id = _ascii(payload, pos, 4);
      final size = _u32le(payload, pos + 4);
      final start = pos + 8;
      if (size < 0 || start + size > payload.length) break;
      final value = _utf8Text(payload, start, start + size);
      if (value.isNotEmpty) {
        switch (id) {
          case 'INAM':
            tag.title ??= value;
          case 'IART':
            tag.artist ??= value;
          case 'IPRD':
            tag.album ??= value;
          case 'ICRD':
            tag.year ??= _parseYear(value);
          case 'IGNR':
            tag.genre ??= value;
          case 'ITRK':
          case 'IPRT':
            tag.trackNo ??= _parseIntPrefix(value);
          default:
            break;
        }
      }
      pos = start + size + (size.isOdd ? 1 : 0);
    }
  }

  // -------------------------------------------------------------------------
  // MP4 / M4A
  // -------------------------------------------------------------------------

  Future<void> _readMp4(AudioTagData tag) async {
    if (fileSize < 16) return;
    var pos = 0;
    var guard = 0;
    while (pos + 8 <= fileSize && guard < 64) {
      guard += 1;
      final header = await _reader.read(pos, 16);
      if (header.length < 8) break;
      var size = _u32be(header, 0);
      final type = _ascii(header, 4, 4);
      var headerSize = 8;
      if (size == 1) {
        if (header.length < 16) break;
        size = _u64be(header, 8);
        headerSize = 16;
      } else if (size == 0) {
        size = fileSize - pos;
      }
      if (size < headerSize) break;
      if (type == 'moov') {
        final payloadLen = math.min(size - headerSize, 16 * 1024 * 1024);
        final moov = await _reader.read(pos + headerSize, payloadLen);
        _walkMp4(moov, 0, moov.length, tag);
        break;
      }
      pos += size;
    }
  }

  void _walkMp4(Uint8List data, int start, int end, AudioTagData tag) {
    final atoms = _parseAtoms(data, start, end);
    for (final atom in atoms) {
      final pStart = atom.offset;
      final pEnd = atom.offset + atom.size;
      switch (atom.type) {
        case 'mvhd':
          _parseMvhd(data, pStart, pEnd, tag);
        case 'ilst':
          _parseIlst(data, pStart, pEnd, tag);
        case 'moov':
        case 'udta':
        case 'trak':
        case 'mdia':
          _walkMp4(data, pStart, pEnd, tag);
        case 'meta':
          if (atom.size >= 4) _walkMp4(data, pStart + 4, pEnd, tag);
        default:
          break;
      }
    }
  }

  void _parseMvhd(Uint8List data, int start, int end, AudioTagData tag) {
    if (tag.durationMs != null || start + 4 > end) return;
    final version = data[start];
    int timescale;
    int duration;
    if (version == 1) {
      if (start + 32 > end) return;
      timescale = _u32be(data, start + 20);
      duration = _u64be(data, start + 24);
    } else {
      if (start + 20 > end) return;
      timescale = _u32be(data, start + 12);
      duration = _u32be(data, start + 16);
    }
    if (timescale > 0 && duration > 0) {
      tag.durationMs = (duration * 1000 / timescale).round();
    }
  }

  void _parseIlst(Uint8List data, int start, int end, AudioTagData tag) {
    final items = _parseAtoms(data, start, end);
    for (final item in items) {
      final dataAtoms = _parseAtoms(data, item.offset, item.offset + item.size);
      for (final d in dataAtoms) {
        if (d.type != 'data' || d.size < 8) continue;
        final payloadStart = d.offset + 8;
        final payloadEnd = d.offset + d.size;
        if (payloadStart > payloadEnd) continue;
        switch (item.type) {
          case '©nam':
            tag.title ??= _utf8Text(data, payloadStart, payloadEnd);
          case '©ART':
            tag.artist ??= _utf8Text(data, payloadStart, payloadEnd);
          case 'aART':
            tag.albumArtist ??= _utf8Text(data, payloadStart, payloadEnd);
          case '©alb':
            tag.album ??= _utf8Text(data, payloadStart, payloadEnd);
          case '©day':
            tag.year ??= _parseYear(_utf8Text(data, payloadStart, payloadEnd));
          case '©gen':
            tag.genre ??= _utf8Text(data, payloadStart, payloadEnd);
          case 'gnre':
            if (d.size >= 10) {
              final index = _u16beAt(data, payloadStart) - 1;
              tag.genre ??= _id3GenreName(index);
            }
          case '©lyr':
            final lyric = _utf8Text(data, payloadStart, payloadEnd);
            if (lyric.isNotEmpty) tag.lyrics ??= lyric;
          case 'trkn':
            if (payloadEnd - payloadStart >= 4) {
              final num = (data[payloadStart + 2] << 8) | data[payloadStart + 3];
              if (num > 0) tag.trackNo ??= num;
            }
          case 'disk':
            if (payloadEnd - payloadStart >= 4) {
              final num = (data[payloadStart + 2] << 8) | data[payloadStart + 3];
              if (num > 0) tag.discNo ??= num;
            }
          case 'covr':
            if (tag.coverBytes == null && payloadEnd > payloadStart) {
              tag.coverBytes = Uint8List.sublistView(
                data,
                payloadStart,
                payloadEnd,
              );
            }
          default:
            break;
        }
      }
    }
  }

  int _u16beAt(Uint8List b, int p) => (b[p] << 8) | b[p + 1];

  List<_Atom> _parseAtoms(Uint8List data, int start, int end) {
    final atoms = <_Atom>[];
    var pos = start;
    var guard = 0;
    while (pos + 8 <= end && guard < 256) {
      guard += 1;
      var size = _u32be(data, pos);
      final type = _ascii(data, pos + 4, 4);
      var headerSize = 8;
      if (size == 1) {
        if (pos + 16 > end) break;
        size = _u64be(data, pos + 8);
        headerSize = 16;
      } else if (size == 0) {
        size = end - pos;
      }
      if (size < headerSize) break;
      final payloadStart = pos + headerSize;
      final payloadEnd = math.min(end, pos + size);
      atoms.add(_Atom(type, payloadStart, payloadEnd - payloadStart));
      if (pos + size > end) break;
      pos += size;
    }
    return atoms;
  }
}

class _Atom {
  final String type;
  final int offset;
  final int size;

  const _Atom(this.type, this.offset, this.size);
}

/// 带本地窗口的 Range 读取器，减少标签解析时的网络往返。
class _RangeReader {
  static const int _windowBytes = 256 * 1024;

  final MusicSource source;
  final int fsId;
  final int fileSize;
  int _windowStart = -1;
  Uint8List _window = Uint8List(0);

  _RangeReader({
    required this.source,
    required this.fsId,
    required this.fileSize,
  });

  Future<Uint8List> read(int offset, int length) async {
    if (offset < 0 || length <= 0 || offset >= fileSize) {
      return Uint8List(0);
    }
    final end = math.min<int>(fileSize, offset + length);
    if (_windowStart >= 0 &&
        offset >= _windowStart &&
        end <= _windowStart + _window.length) {
      return Uint8List.sublistView(
        _window,
        offset - _windowStart,
        end - _windowStart,
      );
    }
    final fetchEnd = math.min<int>(
      fileSize,
      offset + math.max<int>(length, _windowBytes),
    );
    try {
      final bytes = await source.fetchBytes(
        fsId,
        start: offset,
        end: fetchEnd - 1,
        maxBytes: fetchEnd - offset,
      );
      if (bytes.isEmpty) return Uint8List(0);
      _windowStart = offset;
      _window = bytes;
      final avail = math.min<int>(length, bytes.length);
      return Uint8List.sublistView(bytes, 0, avail);
    } catch (_) {
      return Uint8List(0);
    }
  }
}

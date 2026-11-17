import 'dart:async';
import 'dart:io';

import '../../domain/reader/reader_jobs.dart';
import '../sync/lan_sync_client.dart';

/// Session-owned file for authenticated publications. The renderer receives a
/// local path and never owns the pairing headers or an HTTP cache entry.
class ReaderDownload {
  ReaderDownload._(this._directory, this.file);

  final Directory _directory;
  final File file;

  static Future<ReaderDownload> open(
    RemoteMediaSource source,
    ReaderCancellation cancellation,
  ) async {
    cancellation.check();
    final directory = await Directory.systemTemp.createTemp(
      'tangerine-reader-',
    );
    final download = ReaderDownload._(
      directory,
      File('${directory.path}/publication'),
    );
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 20);
    void abort() => client.close(force: true);
    final removeListener = cancellation.onCancel(abort);
    final deadline = Timer(const Duration(minutes: 10), abort);
    try {
      cancellation.check();
      final request = await client.getUrl(source.uri);
      request.followRedirects = false;
      source.headers.forEach(request.headers.set);
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      const limit = 512 * 1024 * 1024;
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > limit) {
        throw StateError(
          'The host could not supply this publication (maximum 512 MiB).',
        );
      }
      final sink = download.file.openWrite();
      var bytes = 0;
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 30)).map((chunk) {
            cancellation.check();
            bytes += chunk.length;
            if (bytes > limit)
              throw StateError('The publication exceeds 512 MiB.');
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      cancellation.check();
      if (bytes == 0 ||
          response.contentLength >= 0 && response.contentLength != bytes) {
        throw StateError('The publication download was incomplete.');
      }
      return download;
    } catch (_) {
      await download.dispose();
      rethrow;
    } finally {
      deadline.cancel();
      removeListener();
      abort();
    }
  }

  Future<void> dispose() async {
    try {
      await _directory.delete(recursive: true);
    } on FileSystemException {
      // The temporary directory may already have been cleaned up by the OS.
    }
  }
}

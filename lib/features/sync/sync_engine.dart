import 'dart:io';

import '../chat/data/conversation_database.dart';
import 'dav_client.dart';
import 'sync_config.dart';
import 'sync_pack.dart';
import 'sync_merge.dart';

// Transfers run off the UI isolate. Network operations never hold a SQLite
// transaction. A head is the commit point of a device's upload.
class SyncEngine {
  SyncEngine(this.db, this.config, {this.allowFiles = true})
    : target = config.target;
  final ConversationDatabase db;
  final SyncConfig config;
  final bool allowFiles;
  final String target;

  Future<int> push(SyncPlan plan) async {
    // Windows can have more than one process open on this local database.
    // Keep an older upload from publishing its head after a newer one.
    final lock = await File('${db.directory}/webdav-upload.lock')
        .open(mode: FileMode.append);
    try {
      await lock.lock();
      final current = db.inspect(target);
      if (current.published != plan.published ||
          current.device != plan.device) {
        throw const DavException('其他窗口已更新上传进度，请重试。');
      }
      return await _publish(plan);
    } finally {
      await lock.close();
    }
  }

  Future<int> _publish(SyncPlan plan) async {
    final remote = DavClient(config);
    try {
      final uploaded = <String>{};
      if (allowFiles && (config.images || config.files)) {
        final files = db.transfers(target, upload: true);
        for (final entry in files.entries) {
          if (!config.transfers(entry.value)) continue;
          final bytes = db.file(entry.key);
          if (bytes == null) continue;
          await remote.putBlob(entry.key, bytes);
          uploaded.add(entry.key);
        }
      }
      final count = plan.sequence - plan.published;
      if (count > 0) {
        for (var i = plan.published + 1; i <= plan.sequence; i++) {
          await remote.putChange(plan.device, i, db.outgoing(target, i));
        }
        var checkpoint = plan.snapshot;
        if (plan.sequence - checkpoint >= 100) {
          final snapshot = db.snapshot(target, plan.sequence);
          if (snapshot != null && snapshot.length < 32 * 1024 * 1024) {
            await remote.putSnapshot(plan.device, plan.sequence, snapshot);
            checkpoint = plan.sequence;
          }
        }
        await remote.publishHead(
          plan.device,
          plan.sequence,
          snapshot: checkpoint == 0 ? null : checkpoint,
        );
        db.acknowledge(target, plan.sequence, checkpoint, uploaded);
      } else if (uploaded.isNotEmpty) {
        db.acknowledge(target, plan.sequence, plan.snapshot, uploaded);
      }
      return count + uploaded.length;
    } finally {
      remote.close();
    }
  }

  Future<SyncDownload> pull(SyncPlan plan) async {
    final remote = DavClient(config);
    try {
      final heads = await remote.heads();
      if ((heads[plan.device] ?? 0) > plan.sequence) {
        throw const DavException('本机设备编号与云端进度不一致，已暂停拉取。');
      }
      for (final prior in plan.seen.entries) {
        final committed = prior.key == plan.device
            ? plan.published
            : prior.value;
        if ((heads[prior.key] ?? 0) < committed) {
          throw const DavException('云端历史缺失或已回退，请检查 WebDAV 目录。');
        }
      }
      var input = SyncDownload(plan);
      if (input.seen.isEmpty && remote.snapshots.isNotEmpty) {
        final best = remote.snapshots.entries.reduce(
          (a, b) => a.value >= b.value ? a : b,
        );
        try {
          final bytes = await remote.readSnapshot(best.key, best.value);
          input.restore(unpack(bytes), best.key, best.value, heads);
        } catch (_) {
          // A missing, stale or corrupt optional snapshot can always be
          // rebuilt from the original changes. Discard any partial seed.
          input = SyncDownload(plan);
        }
      }
      final waiting = <String, SyncJson>{};
      while (true) {
        var advanced = false;
        for (final head in heads.entries) {
          final device = head.key;
          var next = (input.seen[device] ?? 0) + 1;
          while (next <= head.value) {
            final change =
                waiting[device] ??
                unpack(await remote.readChange(device, next));
            if (!input.accept(change, device, next)) {
              waiting[device] = change;
              break;
            }
            waiting.remove(device);
            advanced = true;
            next++;
          }
        }
        if (waiting.isEmpty) break;
        if (!advanced) throw const FormatException();
      }
      if (allowFiles && (config.images || config.files)) {
        final present = db.presentFiles();
        final wanted = db.transfers(target, upload: false);
        for (final ref in fileRefs([
          for (final row in input.seed.values) row['messages'],
          input.deltas,
        ])) {
          if (!present.contains(ref.hash)) wanted[ref.hash] = ref.mime;
        }
        var fileBytes = 0;
        for (final entry in wanted.entries) {
          if (!config.transfers(entry.value)) continue;
          // Keep a single transaction bounded on mobile. Remaining files
          // are still referenced and can be hydrated on the next pull.
          if (fileBytes >= 96 * 1024 * 1024) {
            input.moreFiles = true;
            break;
          }
          try {
            final bytes = await remote.readBlob(entry.key);
            input.blobs[entry.key] = bytes;
            fileBytes += bytes.length;
          } on DavMissing {
            // The sender may have disabled this file type. Keep its hash and
            // try again even when no new message has been posted.
          }
        }
      }
      return input;
    } finally {
      remote.close();
    }
  }
}

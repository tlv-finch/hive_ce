# Findings

Counterexamples to [PROPERTIES.md](PROPERTIES.md) on 2.19.3: 109 after merging
reports with one cause. Two reviewers judged each, except the long UTF-8 key and
the last four, which were checked directly. *2.26.4* says whether the newest
upstream still has it, *This fork* whether it is fixed here.

Tests are in `hive_props/test/findings/`; run them with `dart test -t finding`
(web ones with `-p chrome`). They fail on 2.19.3. Those of bugs that are not
fixed are skipped, with the reason.

Crashes, power loss and most disk errors are simulated. Everything ran on macOS;
no Android or iOS device was used.

| Property | Finding | 2.26.4 | This fork | Tests |
|---|---|---|---|---|
| - | IsolatedHive.close() does not shut the isolate down, so a Dart program that used it never exits | broken | yes | `isolated_close-keeps-process-alive` |
| C1 | A string or key that starts with U+FEFF loses that character on reading, and two keys can merge | broken | yes | `codec_leading_bom` |
| C1 | An empty list made by `const []` in generic code is stored as List<int>, so a Box<List<String>> throws when it is read back | broken | yes | `codec_empty_never_list` |
| C1 | Set<bool> comes back as Set<dynamic>, so a Box<Set<bool>> cannot be read after a reopen | broken | yes | `codec_set_of_bool` |
| C1 | A map entry whose key cannot be looked up again is stored with a null value | fixed | yes | `codec_nan_map_key` |
| C1 | HiveAesCipher.encrypt ignores inpOff and decrypt ignores outOff | broken | yes | `encryption_cipher_ignores_offsets` |
| C2 | Release builds check no keys: an over-long, negative or over-32-bit key is accepted, then the box will not open or the key comes back as another one | broken | yes | `codec_release_keys`, `model_add_after_max_key` |
| C2 | Keys containing half a surrogate pair are accepted but stored as U+FFFD, so the key changes on reopen and distinct keys merge | broken | yes for keys (refused); in values they still become U+FFFD | `codec_lone_surrogate` |
| C2 | A key of at most 255 characters but more than 255 UTF-8 bytes (86 CJK characters) wraps the length byte; the box never opens again | broken | yes: refused; keys already stored stay damaged | `codec_long_utf8_key` |
| C4 | ignoreTypeId on an object inside a list or map misreads everything after it | broken | no: the format stores no object size; documented | `codec_ignore_type_id_nested` |
| C4 | ignoreTypeId(id) without a type argument makes put() succeed while storing nothing for other classes | broken | yes | `codec_ignore_type_id_writes_null` |
| C4 | An adapter registered for a class that is a List, Set or Map is never used for writing | broken | yes | `codec_collection_adapter_bypassed` |
| C4 | When no adapter matches the exact runtime type, the first registered match is used rather than the most specific one | broken | yes | `codec_supertype_adapter_wins` |
| C4 | An enum value the running code does not know is read as the first enum value, and saving it back destroys the real one. | broken | no: throwing would stop boxes that open today; documented | `r2-adapter-evolution_unknown-enum-becomes-first` |
| C4 | A null saved in a nullable field that has a default comes back as the default. | broken | no: adapters cannot tell it from a missing field; documented | `r2-adapter-evolution_stored-null-becomes-default` |
| C4 | A deleted or overwritten value of a retired type still stops an eager box from opening. | broken | yes | `r2-adapter-evolution_dead-record-blocks-open` |
| C4 | registerAdapter(override: true) can be silently ignored: with typeId 16-20 matching a built-in type's own number, or when the type already has two adapters. | broken | yes | `r2-adapter-evolution_override-ignored` |
| C4 | A class with exactly 256 fields, numbered 0-255 as allowed, is stored with a field count of 0 and loses everything. | broken | the generator refuses such classes | `r2-adapter-evolution_256-fields-wrap-to-0` |
| C5 | One flipped bit in a record's length field can make a lazy box fail to open with Out of Memory, every time | broken | yes | `codec_lazy_length_oom`, `crash-single_lazy-length-alloc` |
| M1 | box.keys.skip(n) and box.values.skip(n) crash when n is greater than the number of entries plus nothing left to take | fixed | yes | `model_iterator_past_end` |
| M1 | With a comparator that treats different keys as equal, keys and keyAt/toMap disagree, and compact plus reopen renames the entry | broken | yes | `model_comparator_equal_keys` |
| M1 | valuesBetween ignores the box's comparator for endKey and runs to the end of the box | broken | yes | `model_values_between_end_key` |
| M1 | deleteAt throws for an index that does not exist, although its documentation says nothing happens | broken | yes | `model_delete_at_out_of_range` |
| M1 | openBox accepts names the file system cannot hold: a 250-character name breaks at the first compaction, and a NUL in the name destroys the data | broken | yes | `model_box_name_validation` |
| M1 | Inside a web transaction, getAllKeys, getAllValues, and get after clear() do not see the transaction's own writes | broken | yes | `web_transaction_reads_miss_its_writes` |
| M2 | On an eager isolated box, reading one value that was loaded at open copies the whole box file between isolates; clear() with a watcher copies it once per entry | fixed | yes | `isolated_get-copies-whole-file` |
| M2 | A second IsolatedHive.init() made before the first finishes throws LateInitializationError | broken | yes | `isolated_overlapping-init` |
| M2 | IsolatedHive.openBox(bytes: ...) opens a non-empty box whose values cannot be read | fixed | yes | `isolated_open-from-bytes` |
| M2 | init(path) in one isolate silently moves where every other isolate opens its boxes | broken | yes | `isolated_init-path-shared` |
| M4 | A put rejected because a HiveObject is already stored elsewhere is still partly applied: to memory only in an eager box, to the file only in a lazy box | broken | yes | `watch_rejected_putall`, `overlap-eager_partial_putall_no_transaction`, `overlap-lazy_rejected-object-is-written` |
| M4 | IsolatedBox.watch(): after the last listener cancels and someone listens again, every event arrives twice (once more per cycle) | fixed | yes | `watch_isolated_relisten` |
| M4 | IsolatedBox.watch() emits a 'Box has already been closed' error once the box has been closed and reopened | broken | yes | `watch_isolated_reopen`, `open-close_isolated_reopened_watch_errors` |
| M4 | The BoxEvent for a delete equals the event for the put before it, so watch().distinct() drops the delete | broken | yes | `watch_event_equality` |
| M4 | When N isolates open an IsolatedBox at the same time, watch() delivers every change N times | broken | yes | `processes_isolated-watch-duplicates`, `isolated_open-race-duplicates-events` |
| M5 | compact() can return before anything is compacted, and forgets dead records made while it ran, so later compactions do nothing | broken | yes | `overlap-eager_compact_forgets_garbage` |
| M5 | Delete records for keys that are not in the box are never counted as garbage, so compact() leaves them in the file | broken | yes | `r2-patched-overlap_orphan-tombstones-not-counted` |
| M6 | After a failed put or delete the box contents are reverted but the HiveObject links are not | partly fixed | yes | `watch_failed_write_links`, `overlap-eager_rollback_detaches_object`, `disk-full_rollback-unbinds-hive-objects` |
| M6 | HiveList: dispose() and castHiveList() throw after a member was deleted, and storing and re-adding a deleted object duplicates it | broken | yes | `watch_list_after_delete` |
| M6 | A HiveList that is stored, or not yet read, links to an unrelated object once a deleted object's key is reused | broken | yes | `watch_list_key_reuse` |
| M6 | Closing a box leaves its HiveObjects and HiveLists bound to the closed box | broken | yes | `watch_close_keeps_links` |
| M6 | get(key, defaultValue: object) marks the unstored default as stored, and it can later delete the real record | broken | yes | `watch_default_value_link` |
| M6 | In a lazy box, an object that was replaced or deleted by key stays linked, so deleting it deletes its successor | broken | yes | `watch_lazy_never_unlinked` |
| M6 | HiveObject.delete() unlinks the object from a lazy box it was stored in while the delete was still running | broken | yes | `r2-patched-overlap_delete-unlinks-moved-object` |
| M6 | Updating a HiveObject by putting a new one under its key silently removes it from every live HiveList; after a reopen it is back. | broken | yes | `r2-adapter-evolution_replaced-object-leaves-lists` |
| O1 | Compaction drops the saved value of any key that has an unfinished put; if that put fails or the app dies, the value is lost, and the next compaction can destroy the whole box | broken | yes | `overlap-eager_compact_drops_uncommitted`, `crash-single_compaction-drops-old-value`, `power-loss_compaction-drops-key-being-overwritten`, `disk-full_compaction-then-failed-put-loses-key` |
| O1 | On web, a putAll that throws has already stored the entries before the bad one | fixed | yes | `web_put_all_half_stored` |
| O2 | In a web transaction, deleteAll([a, b]) followed by put(b) ends with b deleted | fixed | yes | `web_transaction_reorders_delete_all` |
| O3 | A lazy get queued behind a put (or delete) and a compaction silently returns another key's value | broken | yes | `overlap-lazy_get-across-compaction` |
| O3 | A lazy get called while clear() is running throws 'Maybe your box is corrupted' | broken | yes | `overlap-lazy_get-during-clear`, `overlap-lazy_clear-resets-add-key` |
| O4 | close() during a lazy put or any clear makes that call throw 'Cannot add new events after calling close', although its disk work was done | broken | yes | `watch_close_in_flight`, `overlap-eager_clear_then_close`, `open-close_write_in_flight_at_close_throws` |
| O4 | A second close() returns at once while the first is still writing; reopening then opens the same file twice and overwrites records | broken | yes | `overlap-eager_second_close_early`, `open-close_close_returns_early` |
| O4 | close() never finishes while a watch() subscription is paused, and openBox then hands back the closed box | broken | yes | `overlap-eager_paused_watch_hangs_close`, `open-close_paused_watcher_hangs_close` |
| O4 | A put followed by close() reports 'Box has already been closed' although it was written | broken | yes | `overlap-eager_autocompact_after_close`, `open-close_auto_compaction_after_close_throws`, `disk-full_put-fails-but-is-stored` |
| O5 | Opening a box while its close is still finishing starts a second backend on the same file; writes that completed are lost | broken | yes | `open-close_reopen_overlaps_close` |
| O5 | openBox called right after close() returns the box that is closing | broken | yes | `open-close_open_returns_closing_box` |
| O5 | BoxCollection.openBox(preload: true) opens a different file from preload: false | broken | yes | `open-close_collection_preload` |
| O5 | When one IsolatedHive client closes a box, other clients keep a dead handle they cannot use, close or reopen | broken | yes | `open-close_isolated_second_client_stuck`, `processes_isolated-close-breaks-others` |
| O5 | After a failed open, two callers that retry at about the same time each get their own Box on the same file, and one's completed writes are lost | fixed | yes | `encryption_retry_after_failed_open`, `web_open_retry_race` |
| O5 | Opening an IsolatedBox while another isolate is closing it throws 'Box not found. Did you forget to call Hive.openBox()?' | broken | yes | `processes_isolated-open-during-close`, `isolated_delete-strands-handler` |
| O5 | When close() is called twice, the slower one unregisters the box that was opened in between | broken | yes | `isolated_double-close-kills-reopened-box` |
| O5 | openBox made while an isolated close() is running returns the box that is closing | broken | yes | `isolated_close-then-open` |
| O5 | With asserts off, IsolatedHive.init hangs forever if the registered Hive isolate is gone *(disputed)* | broken | yes: throws after a minute | `isolated_dead-port-hangs-init` |
| O5 | Opening a collection box twice at once with preload gives two boxes with separate caches | broken | yes | `web_collection_box_opened_twice` |
| D1 | In an eager box, delete(k) reports success while an earlier delete of k is still unwritten, so the key comes back after a kill or if the earlier delete fails | broken | yes | `watch_delete_during_failing_delete`, `overlap-eager_repeat_delete_early`, `disk-full_second-delete-reports-success` |
| D3 | compact() replaces the box file with one it never fsynced, so a power loss can empty the whole box, including records flushed long before | fixed | yes | `power-loss_compaction-not-fsynced` |
| D3 | Regression in 2.26.4: a new or just-cleared box whose first page was lost in a power cut can never be opened again | broken | yes | `power-loss_upstream-first-frame-unopenable` |
| D3 | After one failed flush(), the next flush() reports success although the earlier records may never have reached the disk; a power loss then loses them and everything written after them. | broken | yes | `r2-fault-then-crash_flush-retry-after-failed-fsync` |
| F1 | Records from a failed batch stay in the file and come back on reopen, undoing later completed writes | broken | yes | `disk-full_partial-write-comes-back`, `disk-full_failed-rename-appends-after-garbage` |
| F1 | Rolling back a put made after clear() brings a cleared value back in memory | broken | yes | `disk-full_clear-then-failed-put-resurrects` |
| F2 | One early compaction failure turns every later compact() into a silent no-op until the box is reopened | partly fixed | yes | `disk-full_compaction-never-again`, `disk-full_failed-compaction-keeps-its-file` |
| F2 | If compaction cannot reopen the box file, the box is dead and close() fails too | broken | yes | `disk-full_compaction-reopen-fails` |
| F2 | Compaction reads each run of dead records into memory as one block, so the most bloated boxes are the ones it cannot shrink; past 2 GB it always fails | fixed | yes | `r2-big-boxes_compaction-loads-dead-gap` |
| F3 | An open refused because another process holds the lock deletes that process's lock file, so the next attempt succeeds and both write | fixed | yes | `open-close_failed_open_deletes_foreign_lock`, `processes_failed-open-unlocks` |
| F3 | If close() fails in its last step, the isolated box stays registered as open but is dead, and openBox keeps returning it | broken | yes | `isolated_failed-close-stays-open` |
| F3 | On a full disk no existing box can be opened, not even to read it, because opening must first create and write <name>.lock. | broken | yes | `r2-fault-then-crash_full-disk-blocks-open` |
| F3 | An open that fails at its second step leaks a file descriptor, so running short of descriptors makes the shortage worse | broken | yes | `r2-open-close-faults_failed-open-leaks-descriptor` |
| F3 | On a full disk no closed box can be opened, not even to read it, because opening must first write the .lock file | broken | yes | `r2-open-close-faults_full-disk-blocks-reading` |
| K1 | With default crash recovery, a wrong key, a missing key, or a key on a plain box erases the whole file and opens an empty box without error | fixed | yes | `encryption_wrong_key_erases_box` |
| K1 | IsolatedHive accepts a key for a box written without one, even with crashRecovery off; reads throw and new writes leave a mixed file | broken | yes | `encryption_isolated_key_on_plain_box` |
| K1 | On web nothing checks the key: lazy boxes open with any key or none, a wrong value can be returned as real, and one write with the wrong key makes the box unopenable | broken | partly: a missing key on an old lazy box, or a key on a plain box, only logs a warning | `encryption_web_no_key_check`, `web_wrong_key_not_noticed` |
| K1 | A second isolate can join an open encrypted box with no key or a different one, and its writes then cannot be read | broken | yes | `isolated_second-isolate-wrong-cipher` |
| K2 | The .lock file does not keep out a second isolate of the same process; both openers write over, or truncate, each other's completed writes | broken | no: file locks do not apply within a process | `processes_isolates-not-locked`, `swap_reading-lock-file-drops-lock` |
| K2 | Opening deletes .hivec, opens the file and records the write position before taking the lock | broken | yes | `processes_files-touched-before-lock` |
| K2 | close() releases the lock and then deletes the lock file, which by then may belong to another process | broken | yes | `processes_close-deletes-new-lock` |
| K2 | deleteBoxFromDisk deletes a box that another process has open, and that process keeps writing 'successfully' to nothing | broken | yes | `processes_delete-ignores-lock` |
| K2 | Two isolates calling IsolatedHive.init at the same time each start their own hive isolate, even with an IsolateNameServer | broken | yes | `processes_isolated-double-init`, `isolated_init-race-two-hive-isolates` |
| K3 | A compaction that finishes after a backup was moved into place renames the old data over it | broken | yes | `swap_compaction-overwrites-restored-file` |
| K4 | deleteBoxFromDisk while the box is opening deletes the files from under it; the opened box writes to an unlinked file | broken | yes | `open-close_delete_races_open` |
| K4 | A deleted box comes back after a failed compaction, because deleteFromDisk leaves the .hivec file | broken | yes, except that a lone `.hivec` next to no `.hive` file is still used | `open-close_delete_leaves_hivec`, `crash-single_delete-restores-stale-hivec`, `swap_lone-hivec-adopted` |
| K4 | deleteFromDisk on a closed box throws "File closed" and leaves the file; two deletes at once make one fail | broken | yes | `open-close_delete_after_close_throws`, `swap_missing-lock-breaks-close` |
| K4 | deleteBoxFromDisk(name, path: p) deletes the open box of that name in another directory and leaves the one at p | broken | yes | `open-close_delete_ignores_path` |
| K4 | BoxCollection.deleteFromDisk (files) deletes nothing of the collection, and deletes unrelated boxes that share a name | broken | yes | `open-close_collection_delete` |
| K4 | Web: deleteBoxFromDisk with a collection deletes nothing, and leaks a connection | broken | yes | `open-close_web_collection_delete_noop`, `web_box_in_collection_delete_noop` |
| K4 | BoxCollection.deleteFromDisk on web completes before anything is deleted, and also when the delete is blocked | broken | yes | `web_collection_delete_not_awaited` |
| K4 | deleteBoxFromDisk reports success without deleting anything when it cannot look at the files | broken | yes | `r2-open-close-faults_delete-reports-success-unseen` |
| W1 | A box opened while another tab writes can hold every value under the wrong key | broken | yes | `web_open_mixes_up_values` |
| W1 | A CollectionBox of List<String> or Map<String, int> accepts values on web but throws when they are read after a reload | broken | yes | `web_typed_collection_box_unreadable` |
| W2 | On web, put/putAll/clear report success before the IndexedDB transaction commits, so a commit that fails loses the write silently | partly fixed | yes | `web_put_resolves_before_commit`, `web_transaction_never_reports` |
| W2 | After one BoxCollection.transaction whose action throws, no later write in that collection is ever stored | broken | yes | `web_failed_transaction_swallows_writes` |
| W2 | A put made elsewhere while a transaction runs is reported done and then lost | broken | yes | `web_transaction_captures_other_writes` |
| W3 | Web: boxExists leaks a connection, so deleting the box waits (up to ~30 s seen); opening a second box in a collection hangs. In 2.26.4 the latter hangs only while the first box is open | partly fixed | yes | `open-close_web_box_exists_blocks_delete`, `open-close_web_collection_second_box_hangs`, `web_delete_in_absent_collection_hangs` |
| W3 | Deleting a box that is open in another tab never finishes, and blocks later opens of it | broken | yes | `web_delete_blocked_by_other_tab` |
| W4 | On web, BoxCollection.open(key: cipher) ignores the key and stores everything in the clear | broken | yes | `encryption_web_collection_ignores_key`, `web_collection_ignores_key` |
| W4 | On web, asking boxExists for a collection that does not exist creates it empty and makes it unusable *(disputed)* | partly fixed | yes | `web_box_exists_creates_collection`, `web_new_box_in_collection` |
| W4 | Two tabs on one box overwrite each other's add(), and never see each other's writes | broken | yes for `add()`; tabs still do not see each other's writes | `web_two_tabs_overwrite` |
| O2 | Eager: `clear(); put(0, x)` ends with an empty box in memory | broken | yes | `../box_model`, `../ordering` |
| O2 | Lazy: `put(0, x); delete(0)` keeps 0 | broken | yes | `../ordering` |
| W1 | Storing a `Uint8List` view stores its whole backing buffer | fixed | yes | `hive_web/` (Bombadil) |
| W1 | `List<String>` and `List<double>` lose their element type | fixed | yes | `hive_web/` (Bombadil) |

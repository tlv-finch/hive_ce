# What hive_ce should guarantee

Properties of hive_ce 2.19.3 (`d3ec164`), for Hegel (files, `hive_props/`) and
Bombadil (IndexedDB, `hive_web/`).

**Basis**: *promised* = documented, or stated by the code's own checks and
tests; *implied* = what any caller would assume.

**2.19.3** and **Fork** (this repository): *fails* = [FINDINGS.md](FINDINGS.md)
has a counterexample; *holds* = none found. A number points to the exceptions
below.

## C. Encoding

| | Property | Basis | 2.19.3 | Fork |
|---|---|---|---|---|
| C1 | Any supported value (nested lists, maps, sets, bytes; plain or encrypted) reads back equal and of the same type. Ints within ±2^53. | promised | **fails** | **fails** ¹ |
| C2 | Every key Hive accepts reads back as that key and never damages its record. | promised | **fails** | holds |
| C4 | Custom adapters at every legal typeId, nested, inside lists and maps, read back equal; an unknown typeId fails that read and leaves the file unchanged. | promised | **fails** | **fails** ² |
| C5 | A record with any flipped bit is rejected, never read as something else. | promised | **fails** | holds |

## M. One call at a time, a box is a sorted map

| | Property | Basis | 2.19.3 | Fork |
|---|---|---|---|---|
| M1 | Any sequence of put, putAll, add, delete, clear, compact and reopen leaves keys, order, length, `keyAt`, `getAt` and values equal to a sorted map's. Eager, lazy, encrypted. | promised | **fails** | holds |
| M2 | Eager and lazy boxes, and Box and IsolatedBox, given the same calls hold the same contents. | implied | **fails** | holds |
| M3 | `add` returns a key no live entry has, and never overwrites one. | promised | **fails** | holds |
| M4 | `watch` reports each change once, in order; replaying its events rebuilds the box. | promised | **fails** | holds |
| M5 | `compact` changes no visible content, and the file then holds exactly the live records. | promised | **fails** | holds |
| M6 | A HiveObject knows its box and key exactly while it is stored; HiveList drops deleted objects. | promised | **fails** | holds |
| M7 | The skip list agrees with a sorted list for any insert/delete/index sequence and any comparator. | implied | holds | holds |

## O. Overlapping calls (no await between them)

| | Property | Basis | 2.19.3 | Fork |
|---|---|---|---|---|
| O1 | Once all calls finish, memory equals disk: reopening changes nothing. | implied | **fails** | holds |
| O2 | The result is the one the same calls give in the order they were made. | implied | **fails** | holds |
| O3 | A lazy read during writes or compaction returns a value that key held at some moment of the read, never another key's and never an error. | implied | **fails** | holds |
| O4 | Closing with writes in flight completes them or fails them; none is reported done and lost. | implied | **fails** | holds |
| O5 | Opening a box twice at once gives the same box; close then open at once gives a working box that sees every completed write. | implied | **fails** | holds |

## D. Crashes

| | Property | Basis | 2.19.3 | Fork |
|---|---|---|---|---|
| D1 | Killed at any byte, the box reopens with every completed write, and otherwise only a prefix of those in flight. | promised | **fails** | holds |
| D2 | The same when killed during recovery, compaction, open or close, and over repeated crashes. | promised | **fails** | holds |
| D3 | After power loss, everything before the last completed `flush()` is there, also across a compaction. | implied | **fails** | holds |
| D4 | Recovery never drops a record that was intact and came before the damage. | promised | **fails** | holds |
| D5 | Damage in one record does not lose the intact records after it, unless they can't be told from a copy of a box inside the damaged value. | implied | **fails** | holds |

## F. A failing disk

| | Property | Basis | 2.19.3 | Fork |
|---|---|---|---|---|
| F1 | When a write fails (disk full, partial write) the call throws, memory returns to its value before the call, and later writes still survive a reopen. | implied | **fails** | holds |
| F2 | A failed compaction loses nothing, and compaction works again afterwards. | implied | **fails** | holds |
| F3 | A failed open or close leaves the box openable, with its data. | implied | **fails** | holds |

## K. Keys, locks and other processes

| | Property | Basis | 2.19.3 | Fork |
|---|---|---|---|---|
| K1 | Opening with the wrong key, or none, throws and leaves the file byte-for-byte the same. | implied | **fails** | **fails** ⁵ |
| K2 | A second process (or isolate) opening an open box fails or waits; it never damages the file. | implied | **fails** | **fails** ³ |
| K3 | Files swapped underneath a closed box (a backup restore) open with exactly the new contents. | implied | **fails** | **fails** ⁴ |
| K4 | `deleteFromDisk` leaves nothing behind, and a box opened after it is empty. | promised | **fails** | holds |

## W. IndexedDB (Bombadil)

| | Property | Basis | 2.19.3 | Fork |
|---|---|---|---|---|
| W1 | Each key holds what its writes allow, by type and content, including after a page reload. | promised | **fails** | holds |
| W2 | A write that completed survives a reload at any moment. | implied | **fails** | holds |
| W3 | Every write finishes, and every open finishes, within 10 s; nothing goes uncaught. | implied | **fails** | holds |
| W4 | Two tabs on one box, collections, encryption and deletion keep W1-W3. | implied | **fails** | **fails** ⁵ ⁶ |

## Exceptions in the fork

1. Half a surrogate pair in a string value is stored as U+FFFD.
2. An object of an ignored type inside a list or map misreads what follows it,
   an unknown enum value reads as the first one, and a stored null reads as the
   default of its field.
3. Isolates of one process are not kept apart, and reading the lock file drops
   the lock. Both are how POSIX file locks work.
4. A lone `.hivec` file is opened as the box, since a crash can leave it.
5. On web, a missing key on a lazy box of an older version is not noticed. On
   files, a wrong key still cuts off a single keyed record that follows records
   without a key checksum (written by old versions of IsolatedHive).
6. Tabs do not see each other's writes until they open the box again.

## Set aside

- **C3**, dropped: a value Hive cannot store exactly (int past ±2^53, DateTime
  and Duration microseconds, long BigInt) throws. Not a finding if seen.

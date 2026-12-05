To settle this once and for all, you have to stop thinking in Redis *types* (`String`, `Hash`, `List`, `Set`) and start thinking in Redis **internal encodings** and **allocator slabs** (`jemalloc`).

Every answer below follows directly from five immutable laws of Redis memory.

### The 5 Immutable Laws of Redis Memory

1. **Top-Level Keys Are Expensive (~64–96 bytes each):** Every top-level key pays for a key-table entry, an SDS key string, a 16-byte `robj` header, and `jemalloc` size-class rounding. **If you don't need individual TTLs, bucketing small values into `listpack` Hashes eliminates ~90% of this overhead.**
2. **TTLs Have a Hidden Trap:**
   * A top-level `EXPIRE` adds ~24–40 bytes per key.
   * Whole-key `EXPIRE` on a `Hash`/`List`/`Set` **preserves** compact encodings (`listpack`/`intset`).
   * **The `HEXPIRE` / `HSETEX` Trap (Redis 7.4+/8.0+, Valkey 9+):** Putting a field-level TTL on a Hash immediately **forces the entire Hash out of `listpack` into `hashtable`**, roughly tripling memory for small hashes. Only use field-level TTLs on hashes that are *already* large enough to be hashtables.
3. **The 3 String Encodings:**
   * **`int` (`OBJ_ENCODING_INT`):** Base-10 ASCII signed 64-bit integer (`i64`). Stored **directly inside the 8-byte `robj.ptr` pointer** (**0 bytes** value allocation; values `0..=9999` are globally shared objects = **0 bytes** for `robj` too).
   * **`embstr`:** Any binary/string payload **`<= 44 bytes`**. Fits inside a single contiguous 64-byte `jemalloc` slab (`16B robj + 3B sdshdr8 + 44B data + 1B \0`).
   * **`raw`:** `> 44 bytes`. Two separate allocations (`robj` + SDS buffer).
4. **Compact Collection Cliffs (`CONFIG GET *listpack*`):**
   * **Hash `listpack`:** `<= 512` entries (128 on some cloud defaults) AND every field & value `<= 64 bytes`. Cross *either* limit and it permanently converts to a pointer-heavy `hashtable`. *(Note: Redis 8.10+ also adds **Compact Hashes**, sharing field-name schemas across identical hashes for up to 50% savings.)*
   * **Set `intset` / `listpack`:** Pure integers stay in `intset` (`<= 512` entries → 2, 4, or 8 bytes/int). Small non-integer sets stay in `listpack` (`<= 128` entries, `<= 64B` values).
5. **Rust's Unfair Advantages:**
   * **Redis is 100% binary-safe for BOTH keys and values.** In `redis-rs`, pass raw `&[u8]` keys (e.g. `[b'u', id.to_be_bytes()]` = 9 bytes vs `"user:18446744073709551615"` = 25 bytes). Never Base64/Hex encode.
   * **Never use JSON (`serde_json`).** Your Rust serialization hierarchy for minimum RAM is:
     1. **`bytemuck` / `zerocopy`** (raw packed `Copy` bytes — 0 overhead)
     2. **`bitcode`** (bit-level packing — `bool` is 1 bit, tiny varints, absolute smallest for general structs)
     3. **`postcard`** (byte-aligned varints, `serde`-native, tiny & fast)
     4. **`zstd` (with a trained dictionary)** for blobs `> ~256–512 bytes`.

---

### The 6 Cases: With TTL vs. Without TTL

---

#### 1. Single Primitive (`i64`, `u64`, `bool`, `f64`)

##### **With Individual TTL**
* **Storage:** Top-level Redis **`String`** (`SET key val EX ttl`).
* **Crucial Rust Trick (DO NOT send raw bytes here!):**
  * **`i64` / `i32` / `u32`:** Send as a normal ASCII integer (`con.set_ex(key, val, ttl)`). Sending `val.to_le_bytes()` allocates a 64-byte `embstr`; sending an ASCII `i64` triggers **`OBJ_ENCODING_INT` (0 extra bytes!)**.
  * **`u64`:** Cast `val as i64` before sending so values `> i64::MAX` still trigger `OBJ_ENCODING_INT` instead of `embstr`.
  * **`bool`:** Send `0u8` or `1u8` (hits Redis's global shared integer pool = **0 bytes** for value + `robj`). Never `"true"`/`"false"`.
  * **`f64` / `f32`:** Send `f64::to_bits() as i64` (or `f32::to_bits() as i64`). Storing `"3.141592653589793"` or raw 8 bytes allocates a 64-byte `embstr`; bit-casting to `i64` stores it as **`OBJ_ENCODING_INT` (0 extra bytes)**! *(Skip only if you need Redis `INCRBYFLOAT`.)*

##### **Without TTL** *(assuming many keys)*
* **Dense integer IDs (`0..N`):**
  * **`bool`:** **Bitmap** (`SETBIT k id 1`) → **1 bit per bool** (8 million bools = 1 MB).
  * **Ints / bit-cast floats (`i8`..`i64`, `u1`..`u63`):** **`BITFIELD`** (`BITFIELD k SET i64 #id val`) → **exact bit width, ~0 bytes overhead**. *(If IDs are moderately sparse, shard into chunks of e.g. `id / 4096`.)*
* **Sparse / arbitrary keys (UUIDs, strings):**
  * **Bucketed `listpack` Hash** (`HSET bucket:{hash(k)%M} short_field val`), keeping `<= 512` entries/bucket. Inside a `listpack`, Redis natively compresses ASCII integers into minimal 1–8 byte binary integers. Cuts per-item overhead from ~80 bytes down to **~2–4 bytes**.
  * *(Note: If you literally only have 1 global primitive key without TTL, just use `SET` with `OBJ_ENCODING_INT`.)*
  * *(Bonus TTL hybrid: If approximate expiration is okay—e.g. "expire in 1-minute buckets"—group keys by expiry window into `listpack` Hashes and put one `EXPIRE` on the bucket!)*

---

#### 2. Single Non-Primitive (`String`, `Vec<T>`)

##### **With Individual TTL**
* **Storage:** Top-level Redis **`String`** (`SET key bytes EX ttl`).
* **Rust Encoding:**
  * **`String`:** Raw UTF-8 `&[u8]`. If `<= 44 bytes`, it fits in **`embstr`** (single 64B slab). If `> ~300–500 bytes`, compress with `zstd`.
  * **`Vec<T>` where `T: Copy` (e.g., `Vec<f64>`, `Vec<u32>`):** Send raw contiguous little-endian bytes via `bytemuck::cast_slice(&vec)`. Zero framing overhead! (If values are small/sorted integers, `bitcode` or delta-encoding + `zstd` is even smaller.)
  * **`Vec<T>` where `T: !Copy` (e.g., `Vec<String>`):** Serialize with **`bitcode`** (smallest) or **`postcard`**.
  * *Why not a Redis `List`?* If it's read/written as a single unit, a packed binary `String` avoids `quicklist` headers + per-element `listpack` length prefixes and stays in `embstr` when `<= 44B`.

##### **Without TTL**
* **If serialized payload `<= 64 bytes` (and many keys):** **Bucketed `listpack` Hash** (`<= 512` entries/bucket). Eliminates ~80B/key overhead.
* **If serialized payload `> 64 bytes`:** Top-level Redis **`String`** (`SET`). Do **not** bucket payloads `> 64B` into a Hash—it breaks `listpack` into `hashtable` and actually *increases* memory usage! (At `> 64B`, compress with `zstd` instead.)

---

#### 3. Ordered Array (`Vec<T>` with Set Order)

Choose based on whether you need **whole-blob access** or **Redis-side mutations (`LPUSH`/`RPOP`/`LRANGE`)**:

##### **With TTL**
* **Whole-array read/write (Smallest possible RAM):**
  * Pack as a single binary Redis **`String`** (`bytemuck` for `Copy`, `bitcode`/`postcard` for `!Copy`) + `EXPIRE`.
* **Redis-side push/pop/slice + Whole-Array TTL:**
  * **Redis `List`** (`listpack` / `quicklist`) + `EXPIRE key ttl` (preserves compact encoding!).
  * **Config tuning:** Set **`list-compress-depth 1`** (or `2`) in `redis.conf`—Redis natively LZF-compresses all interior `quicklist` nodes while keeping head/tail fast!
  * **Rust elements:** Push ASCII integers if `T` is numeric (`listpack` bit-packs them natively); otherwise push `bitcode`/`postcard` `&[u8]`.
* **Per-element TTL in an ordered array:**
  * Redis `List` has **no** per-element TTL.
  * *Insertion-ordered:* Use a **Redis `Stream`** (`XADD` with `MINID ~` / `MAXLEN ~`).
  * *Arbitrary order:* Pack `(u32_expire_ts, T)` in a `List` or binary `String` blob and filter/compact lazily in Rust.

##### **Without TTL**
* **Whole-array read/write:** Packed binary **`String`** (or **Bucketed `listpack` Hash** if the entire serialized array is `<= 64 bytes`).
* **Redis-side operations:** **Redis `List`** with `list-compress-depth 1` and larger `list-max-listpack-size` (e.g. `-3` = 16KB nodes if you mostly push/pop ends).

---

#### 4. Unordered Array (Set / Bag without Set Order)

##### **With TTL**
* **Whole-set read/write (Smallest possible RAM):**
  * Sort the elements in Rust, then pack into a Redis **`String`** (`bitcode` or delta-encoded + `zstd`). Sorting before compression turns unordered sets into tiny payloads.
  * *Bonus for integer sets (`u32`):* Serialize a **`roaring::RoaringBitmap`** into a Redis `String`! Beats Redis `intset` and `hashtable` by orders of magnitude on large sets.
* **Redis-side `SADD`/`SREM`/`SISMEMBER` + Whole-Set TTL:**
  * **Pure integers (`i64`/`u32`):** **Redis `Set`** → automatically uses **`intset`** (packed 16/32/64-bit C array, **2–8 bytes/element**, zero pointers). Raise `set-max-intset-entries` from `512` to `2048–4096` if memory is tight ($O(\log N)$ binary search is still sub-microsecond). Add `EXPIRE` (keeps `intset`!).
  * **Strings / Structs:** **Redis `Set`** → uses **`listpack`** up to `128` entries & `<= 64B` elements (Redis 7.2+). Pack elements as tight binary (`bitcode`/`postcard`). Add `EXPIRE`.
  * **Dense integer IDs:** **Bitmap** (`SETBIT`) + `EXPIRE` → **1 bit per member**!
* **Per-element TTL in an unordered set:**
  * **Best for small sets (`<= 128` items, `<= 64B`):** **Sorted Set (`ZSET`)** where `score = expiry_unix_ts`! Stays in `listpack` encoding, and you prune with `ZREMRANGEBYSCORE k -inf <now>`.
  * **Best for huge sets (`> 128` items):** **Hash with `HSETEX`/`HEXPIRE`** (Redis 7.4+/8.0+) using empty value `""` (already a `hashtable` at this scale anyway).

##### **Without TTL**
* **Whole-set read/write:** Binary **`String`** (or **Bucketed `listpack` Hash** if serialized blob `<= 64B`).
* **Redis-side membership:** Exact same **`Set`** (`intset` for ints, `listpack` for small non-ints) or **Bitmap** (1 bit/element for dense IDs). *(If approximate membership is acceptable: Bloom/Cuckoo filter ≈ 10 bits/element).*

---

#### 5. Culmination of `Copy` Primitives (`struct { a: i64, b: f64, c: u16, d: bool, e: bool }`) on One Key

This is where Rust completely crushes dynamic languages.

##### **With Whole-Struct TTL**
* **If read/written as a whole struct (THE ABSOLUTE WINNER):**
  * **Single Redis `String`** (`SET key bytes EX ttl`).
  * **Option A (Fastest + Zero-Copy):** Pack `bool`s into a `u8` (`bitflags` crate), sort fields largest-to-smallest (or `#[repr(C, packed)]`) so there is **0 padding**, and cast with **`bytemuck::bytes_of(&s)`**.
    * Example: `{ a: i64, b: f64, c: u16, flags: u8 }` = **19 bytes** → hits **`embstr`** (`<= 44B`, single 64B allocation, **0 bytes of field names!**).
  * **Option B (Absolute fewest bytes):** Serialize with **`bitcode`**. Packs `bool` into **1 bit** and compresses small integers via varints. Often shrinks a 40-byte struct to 8–15 bytes.
* **If you MUST atomically read/update individual fields on Redis (The Secret Weapon):**
  * **Do NOT use a Hash—use `BITFIELD` on a single Redis `String`!**
  * Map each field to a fixed bit offset (`a` at bit `0`, `b.to_bits()` at bit `64`, `c` at bit `128`, `d` at bit `144`, `e` at bit `145`).
  * You get **atomic partial reads, writes, and `INCRBY`** (`BITFIELD k GET i64 0 INCRBY u16 128 1 SET u1 144 1`), **0 bytes of field names**, and the whole struct stays in a single **`embstr` (`<= 44B`)**!
  * *(Fallback if you want Hash ergonomics: `listpack` Hash with 1-byte field keys `&[0u8]`, `&[1u8]`—or on **Redis 8.10+**, Compact Hashes automatically deduplicate identical field names across keys.)*
* **With Per-Field TTL:** Don't use `HEXPIRE` (destroys `listpack`). Just add a `u32` expiry timestamp field inside your packed Rust struct (+4 bytes) and check it on read.

##### **Without TTL**
* **Whole-struct read/write & packed size `<= 64 bytes`:**
  * **Bucketed `listpack` Hash!** Put `<= 512` packed binary structs (`bytemuck` or `bitcode`) per Hash bucket (`HSET bucket:X struct_id packed_bytes`). Total RAM per struct = **`sizeof(struct) + ~4 bytes`**!
* **Dense integer IDs + partial field updates:**
  * Pack an entire array of structs into a chunked **`BITFIELD` String** (e.g., 256 structs per key, offset = `(id % 256) * STRUCT_BITS`). Zero per-struct overhead + atomic partial updates!
* **Packed size `> 64 bytes`:** Top-level **`String`** (`bytemuck`/`bitcode` or `BITFIELD`).

---

#### 6. Culmination of Non-`Copy` Data (`struct { name: String, tags: Vec<String>, scores: Vec<f64> }`) on One Key

##### **With Whole-Struct TTL**
* **If read/written as a whole struct (THE ABSOLUTE WINNER):**
  * **Single Redis `String`** (`SET key bytes EX ttl`).
  * **Rust Serializer:** **`bitcode`** (absolute smallest) or **`postcard`** (tiny + standard `serde`).
    * *Why this beats Redis Hash:* A Hash duplicates field names and blows up into a `hashtable` the instant *any* single field (`name` or `scores`) exceeds 64 bytes. A binary `String` avoids all of that and hits `embstr` if total `<= 44B`.
  * **Compression:** If serialized size `> ~256–512 bytes`, wrap with **`zstd`** (level 1–3). For millions of uniform structs, **train a Zstd dictionary** on ~1,000 samples—it can shrink even 100-byte structs by 40–60%!
* **If you MUST partially read/update individual fields (e.g., update `scores` without fetching `name`):**
  * **Redis `Hash`** with **1-byte binary field IDs** (`&[0u8]`, `&[1u8]`, `&[2u8]`) and Rust-packed binary values (`&str` bytes for `String`, `bytemuck::cast_slice` for `Vec<f64>`, `bitcode` for `Vec<String>`).
  * *Avoid the 64-byte cliff:* If your struct has few fields (`<= 16`), safely raise `hash-max-listpack-value` (e.g., to `256`–`512`) so slightly larger fields don't trigger `hashtable` promotion.
  * *Note on RedisJSON:* Even with Redis 8.4/8.8's compact homogeneous numeric arrays, raw `bytemuck`/`bitcode` in a `String` or `Hash` uses strictly less RAM for general Rust structs.
* **With Per-Field TTL:**
  * If individual fields are large (`> 64B`, so the Hash is already a `hashtable`) and you want Redis to reclaim heavy fields early: **`HSETEX` / `HEXPIRE`** (Redis 7.4+/8.0+) is genuinely the right tool here.
  * If fields are small: embed `u32` expiry timestamps inside a single `bitcode`-serialized `String`.

##### **Without TTL**
* **If serialized struct `<= 64 bytes` (whole-struct access):** **Bucketed `listpack` Hash** (`<= 512` structs per bucket).
* **If serialized struct `> 64 bytes`:** Top-level **`String`** (`bitcode`/`postcard` + `zstd` if large). Never bucket `> 64B` blobs into a Hash.
* **Partial field access:** **Redis `Hash`** with 1-byte field IDs (or Redis 8.10+ Compact Hashes if you want readable field names).

---

### The Definitive Cheat Sheet

| Data Type | **WITH TTL** (Exact Individual TTL) | **WITHOUT TTL** (At Scale) | Rust Encoding |
| :--- | :--- | :--- | :--- |
| **1. Single Primitive**<br>(`i64`, `bool`, `f64`) | **`String`** (`OBJ_ENCODING_INT`)<br>`bool`→`0`/`1`, `f64`→`to_bits() as i64` | **Bitmap** (`bool`, dense ID)<br>**`BITFIELD`** (ints, dense ID)<br>**Bucketed `listpack` Hash** (sparse) | ASCII base-10 `i64` (never raw bytes!) |
| **2. Single Non-Primitive**<br>(`String`, `Vec<T>`) | **`String`** (`embstr` if `<=44B`) | **Bucketed `listpack` Hash** if `<=64B`<br>**`String`** if `>64B` | `&str` / `bytemuck` (`Copy`) / `bitcode` (`!Copy`) + `zstd` if large |
| **3. Ordered Array**<br>(`Vec<T>`) | *Whole:* **`String`** blob<br>*Ops:* **`List`** (`list-compress-depth 1`) | *Whole:* **`String`** (or bucketed Hash `<=64B`)<br>*Ops:* **`List`** (`list-compress-depth 1`) | Whole: `bytemuck`/`bitcode`<br>List items: ASCII ints or `bitcode` `&[u8]` |
| **4. Unordered Array**<br>(Set) | *Whole:* Sorted **`String`** / `RoaringBitmap`<br>*Ops:* **`Set`** (`intset`/`listpack`)<br>*Item TTL:* **`ZSET`** (score=ts) or **`HSETEX`** (large) | *Whole:* Sorted **`String`** / `RoaringBitmap`<br>*Ops:* **`Bitmap`** (dense IDs) or **`Set`** (`intset` / `listpack`) | Ints: ASCII ints (triggers `intset`)<br>Other: `bitcode` `&[u8]` |
| **5. `Copy` Struct**<br>(`i64`, `bool`, `f64`...) | *Whole:* **`String`** (`embstr` `<=44B`)<br>*Partial ops:* **`BITFIELD` String** | *Whole `<=64B`:* **Bucketed `listpack` Hash**<br>*Partial ops:* **`BITFIELD`** (chunked if dense) | `bitflags` + `#[repr(C, packed)]` `bytemuck` or `bitcode` |
| **6. Non-`Copy` Struct**<br>(`String`, `Vec<f64>`...) | *Whole:* **`String`** blob<br>*Partial ops:* **`Hash`** (1-byte field IDs; `HSETEX` if large fields need own TTL) | *Whole `<=64B`:* **Bucketed `listpack` Hash**<br>*Whole `>64B`:* **`String`** blob<br>*Partial ops:* **`Hash`** (or Redis 8.10 Compact Hash) | `bitcode` or `postcard` (+ trained `zstd` dict if `>256B`) |

**One final rule to verify everything in production:** Never guess—run `OBJECT ENCODING <key>` and `MEMORY USAGE <key>` in `redis-cli` after inserting a sample from Rust. If you see `int`, `embstr`, `intset`, or `listpack`, you have hit the theoretical floor of Redis memory usage.

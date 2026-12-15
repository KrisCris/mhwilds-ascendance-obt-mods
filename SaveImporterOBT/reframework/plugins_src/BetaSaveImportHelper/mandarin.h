// mandarin.h  (part of BetaSaveImportHelper)
//
// The save cipher of Monster Hunter Wilds (RE Engine DSSS "Lime"/Mandarin), as far as needed to
// re-sign a save for another Steam account: decrypt it with the Steam ID that wrote it, encrypt it
// again with another one. Each save file is encrypted with the writer's SteamID64 mixed in, so the
// game only loads a save written under its own Steam ID.
//
// Ported from MandarinJuice by Michal Gebicki (https://github.com/mi5hmash/MandarinJuice):
//
//   MIT License
//
//   Copyright (c) 2026 Michał Gębicki
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//   SOFTWARE.
//
// Monster Hunter Wilds' values: the seed below is an immediate in the game's code (beta build), and
// the Steam ID enters as ~SteamID64 (MandarinJuice's "variant 2"). Both were checked on real saves:
// the base game's data00-1.bin/data001Slot.bin and the beta's own SS4_* files all decrypt with them,
// with every slice checksum and the file signature matching.
//
// File layout: 16-byte header ("DSSS", 2, 0x10 or 0x18, 0), then slices, then a 0x8C-byte footer
// (0x80 bytes salt, u64 length of the decrypted data, u32 Murmur3 signature of everything before it).
// Each slice is a 528-byte header (4 x {key part, key part}, checksum, length left) encrypted with a
// SplitMix64 stream, then 16 KiB x (1..8) of data encrypted with AES-128 in OFB mode.

#pragma once

#include <windows.h>
#include <bcrypt.h>
#include <intrin.h>

#include <atomic>
#include <cstdint>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "bcrypt.lib")

namespace mandarin {

constexpr uint64_t WILDS_SEED = 0x7A36955255266CEDull;
constexpr uint64_t STEAM_BASE = 76561197960265728ull;   // SteamID64 of account 0 (individual, public)
constexpr uint32_t DSSS = 0x53535344;
constexpr size_t HEAD = 0x10, FOOT = 0x8C, SLICE_HEAD = 528, SLICE_UNIT = 1u << 14;

// the number mixed into the cipher for a Steam ID (Wilds: ~SteamID64)
inline uint64_t user_key(uint64_t steam_id) { return ~steam_id; }

// an individual Steam account's SteamID64 (account number in the low 32 bits)
inline bool is_account(uint64_t steam_id) { return steam_id >= STEAM_BASE && steam_id - STEAM_BASE <= 0xFFFFFFFFull; }

inline uint64_t splitmix(uint64_t s) {
    s += 0x9E3779B97F4A7C15ull;
    s = (s ^ (s >> 30)) * 0xBF58476D1CE4E5B9ull;
    s = (s ^ (s >> 27)) * 0x94D049BB133111EBull;
    return s ^ (s >> 31);
}

inline uint64_t rd64(const uint8_t* p) { uint64_t v; memcpy(&v, p, 8); return v; }
inline uint32_t rd32(const uint8_t* p) { uint32_t v; memcpy(&v, p, 4); return v; }
inline void wr64(uint8_t* p, uint64_t v) { memcpy(p, &v, 8); }
inline void wr32(uint8_t* p, uint32_t v) { memcpy(p, &v, 4); }

// ------------------------------------------------------------------------------------------
// big numbers: little-endian 64-bit limbs, 640 bits (the keys are 256 bits, products 320)
// ------------------------------------------------------------------------------------------
constexpr int LIMBS = 10;
struct Big { uint64_t w[LIMBS] = {}; };

inline Big big(const uint64_t* v, int n) { Big r; for (int i = 0; i < n; i++) r.w[i] = v[i]; return r; }
inline Big big(uint64_t v) { Big r; r.w[0] = v; return r; }
inline bool big_eq(const Big& a, const Big& b) { return memcmp(a.w, b.w, sizeof(a.w)) == 0; }
inline bool big_ge(const Big& a, const Big& b) {
    for (int i = LIMBS - 1; i >= 0; i--) if (a.w[i] != b.w[i]) return a.w[i] > b.w[i];
    return true;
}
inline int big_bits(const Big& a) {
    for (int i = LIMBS - 1; i >= 0; i--) {
        if (a.w[i]) { unsigned long b; _BitScanReverse64(&b, a.w[i]); return i * 64 + (int)b + 1; }
    }
    return 0;
}
inline void big_sub(Big& a, const Big& b) {   // a -= b, a >= b
    unsigned char c = 0;
    for (int i = 0; i < LIMBS; i++) c = _subborrow_u64(c, a.w[i], b.w[i], &a.w[i]);
}
inline void big_shl1(Big& a, uint64_t bit) {
    for (int i = LIMBS - 1; i > 0; i--) a.w[i] = (a.w[i] << 1) | (a.w[i - 1] >> 63);
    a.w[0] = (a.w[0] << 1) | bit;
}
// a * b; false if the product doesn't fit
inline bool big_mul(const Big& a, const Big& b, Big& out) {
    uint64_t r[2 * LIMBS] = {};
    for (int i = 0; i < LIMBS; i++) {
        if (!a.w[i]) continue;
        uint64_t carry = 0;
        for (int j = 0; j < LIMBS; j++) {
            uint64_t hi, lo = _umul128(a.w[i], b.w[j], &hi);
            unsigned char c = _addcarry_u64(0, lo, carry, &lo);
            hi += c;
            c = _addcarry_u64(0, r[i + j], lo, &r[i + j]);
            carry = hi + c;
        }
        r[i + LIMBS] = carry;
    }
    for (int i = LIMBS; i < 2 * LIMBS; i++) if (r[i]) return false;
    for (int i = 0; i < LIMBS; i++) out.w[i] = r[i];
    return true;
}
// x / m and x % m (binary long division); m != 0. q and r may be x.
inline void big_divmod(const Big& x_in, const Big& m, Big& q, Big& r) {
    const Big x = x_in;
    q = Big{}; r = Big{};
    for (int i = big_bits(x) - 1; i >= 0; i--) {
        big_shl1(r, (x.w[i / 64] >> (i % 64)) & 1);
        big_shl1(q, 0);
        if (big_ge(r, m)) { big_sub(r, m); q.w[0] |= 1; }
    }
}
inline Big big_powmod(Big b, uint64_t e, const Big& m) {
    Big r = big(1), q, t;
    big_divmod(b, m, q, b);
    while (e) {
        if (e & 1) { big_mul(r, b, t); big_divmod(t, m, q, r); }
        big_mul(b, b, t); big_divmod(t, m, q, b);
        e >>= 1;
    }
    return r;
}

// the key constants (MandarinJuice PrivateKey1 and PrivateKey3)
inline const Big& P1() { static const uint64_t v[] = { 0x25B7A072B96F3BF3ull, 0x82E12918395CE415ull, 0x44D3640ADC9B8AADull, 0x173786AB10C8794Dull }; static const Big b = big(v, 4); return b; }
inline const Big& P3() { static const uint64_t v[] = { 0xC568CEFC4A546FE6ull, 0x8575277BA0B907EFull, 0x31E87613B61D4A34ull, 0x15F7445FBD9F3BF7ull }; static const Big b = big(v, 4); return b; }
// the key part every slice header starts with: P3^0x14 mod P1
inline const Big& header_key() { static const Big b = big_powmod(P3(), 0x14, P1()); return b; }
// what each slice's data key is multiplied with in the header, for one Steam ID:
// (P3^u)^0x14 = (P3^0x14)^u  (mod P1), u = user_key(steam_id)
inline Big personal_key(uint64_t steam_id) { return big_powmod(header_key(), user_key(steam_id), P1()); }

// ------------------------------------------------------------------------------------------
// hashes
// ------------------------------------------------------------------------------------------
inline uint64_t rotl(uint64_t x, int r) { return _rotl64(x, r); }
inline uint64_t rotr(uint64_t x, int r) { return _rotr64(x, r); }

// checksum of a slice's data (CityHash64-like), as MandarinJuice's CalculateSliceDataChecksum
inline uint64_t slice_checksum(const uint8_t* d, size_t n) {
    const int sh = 0x2F;
    const uint64_t salt0 = 0xB492B66FBE98F273ull, salt1 = 0x9AE16A3B2F90404Full;
    const uint64_t len = n;
    auto D = [&](size_t i) { return rd64(d + 8 * i); };
    if (n > 64) {
        const uint64_t mul = 0x9DDFEA08EB382D69ull;
        const uint8_t* lb = d + n - 64;
        auto L = [&](int k) { return rd64(lb + 8 * (8 - k)); };   // L(k) = lastBatch[^k]
        uint64_t xor0 = (L(6) + len) ^ L(3);
        uint64_t x = ((xor0 * mul) >> sh) ^ (xor0 * mul) ^ L(3);
        uint64_t A = (((x * mul) >> sh) ^ (x * mul)) * mul;
        uint64_t sum0 = len + L(8);
        uint64_t sum = sum0 + L(7) + L(6);
        uint64_t rl = rotl(sum, 20);
        sum = sum0 + L(5) + A;
        uint64_t rr = rotr(sum, 21);
        uint64_t B = sum0 + rl + rr;
        sum0 = salt0 + L(7) + L(4) + L(2);
        sum = sum0 + L(3) + L(2);
        rl = rotl(sum, 20);
        sum = sum0 + L(5) + L(1);
        rr = rotr(sum, 21);
        uint64_t C = sum0 + rl + rr;
        uint64_t Dd = sum0 + L(3) + L(2) + L(1);
        uint64_t E = len + L(8) + L(7) + L(6) + L(5);
        uint64_t F = salt0 * L(5) + D(0);
        uint64_t G = L(7) + L(2);
        uint64_t H = 0;
        const size_t laps = (n - 1) / 64;
        for (size_t i = 0; i < laps; i++) {
            const size_t p = i * 8;
            sum = E + F + G + D(p + 1);
            H = (salt0 * rotl(sum, 27)) ^ C;
            sum = B + G + D(p + 6);
            G = salt0 * rotl(sum, 22) + D(p + 5) + E;
            sum = A + Dd;
            F = salt0 * rotl(sum, 31);
            uint64_t m = salt0 * B;
            sum = D(p + 2) + D(p + 1) + D(p);
            E = m + D(p + 3) + sum;
            rl = rotl(m + sum, 20);
            rr = rotr(m + D(p + 3) + D(p) + Dd + H, 21);
            B = m + rl + rr + D(p);
            C += D(p + 4);
            sum0 = C + F;
            Dd = D(p + 7) + D(p + 6) + D(p + 5) + sum0;
            sum = D(p + 6) + D(p + 5) + sum0;
            rl = rotl(sum, 20);
            sum = D(p + 7) + D(p + 2) + sum0 + G;
            rr = rotr(sum, 21);
            C = rl + rr + sum0;
            A = H;
        }
        A = (B ^ C) * mul;
        B = ((A >> sh) ^ A ^ C) * mul;
        A = (Dd ^ E) * mul;
        C = ((A >> sh) ^ A ^ Dd) * mul;
        A = ((G >> sh) ^ G) * salt0 + H;
        Dd = ((B >> sh) ^ B) * mul + F;
        B = ((((C >> sh) ^ C) * mul + A) ^ Dd) * mul;
        A = ((B >> sh) ^ B ^ Dd) * mul;
        return ((A >> sh) ^ A) * mul;
    }
    if (n > 32) {
        const uint64_t mul = len * 2 + salt1;
        const uint8_t* lb = d + n - 32;
        auto L = [&](int k) { return rd64(lb + 8 * (4 - k)); };
        uint64_t A = D(3) * 9 + salt1 * D(2);
        uint64_t B = rotl(A, 22) + L(3);
        uint64_t C = A + L(3);
        uint64_t Dd = salt1 * D(0) + L(1);
        uint64_t E = D(3) * 9 + (Dd ^ L(4)) + 1;
        uint64_t bs = _byteswap_uint64(mul * (rotl(Dd, 21) + (rotr(D(1), 30) + L(3)) * 9 + E));
        bs = _byteswap_uint64(mul * (bs + E + mul * L(2)));
        bs = _byteswap_uint64(mul * (bs + B + C + L(1)));
        bs = mul * (bs + C + D(1)) + mul * L(2) + L(4);
        return mul * ((bs >> sh) ^ bs) + B;
    }
    if (n > 16) {
        const uint64_t mul = len * 2 + salt1;
        const uint8_t* lb = d + n - 16;
        auto L = [&](int k) { return rd64(lb + 8 * (2 - k)); };
        uint64_t A = rotr(D(1) + salt1, 18) + mul * L(1) + D(0) * salt0;
        uint64_t B = mul * ((rotl(D(1) + D(0) * salt0, 21) + rotr(mul * L(1), 30) + salt1 * L(2)) ^ A);
        uint64_t C = mul * ((B >> sh) ^ A ^ B);
        return ((C >> sh) ^ C) * mul;
    }
    if (n >= 8) {
        const uint64_t mul = len * 2 + salt1;
        uint64_t last = rd64(d + n - 8);
        uint64_t A = D(0) - 0x651E95C4D06FBFB1ull;
        uint64_t B = mul * (rotr(A, 25) + last);
        uint64_t C = mul * ((mul * rotl(last, 27) + A) ^ B);
        uint64_t Dd = mul * ((C >> sh) ^ C ^ B);
        return ((Dd >> sh) ^ Dd) * mul;
    }
    if (n >= 4) {
        const uint64_t mul = len * 2 + salt1;
        uint64_t first = rd32(d), last = rd32(d + n - 4);
        uint64_t A = mul * ((first * 8 + len) ^ last);
        uint64_t B = mul * ((A >> sh) ^ A ^ last);
        return mul * ((B >> sh) ^ B);
    }
    if (n > 0) {
        uint64_t A = (0xE16A3B2F90404F00ull * d[n >> 1] + salt1 * d[0]) ^ (0xC3A5C85C97CB3127ull * (len + (uint64_t)d[n - 1] * 4));
        return ((A >> sh) ^ A) * salt1;
    }
    return salt1;
}

// the file signature: Murmur3_32 of all 32-bit words before it, seed 0xFFFFFFFF
inline uint32_t signature(const uint8_t* p, size_t words) {
    uint32_t h = 0xFFFFFFFFu;
    for (size_t i = 0; i < words; i++) {
        uint32_t k = rd32(p + 4 * i) * 0xCC9E2D51u;
        k = _rotl(k, 15) * 0x1B873593u;
        h = 5u * (_rotl(k ^ h, 13) - 0x052250ECu);
    }
    uint32_t b = (uint32_t)(words * 4) ^ h;
    uint32_t x = b ^ (b >> 16);
    uint32_t a = 0x85EBCA6Bu * x;
    uint32_t c = 0xC2B2AE35u * (a ^ (a >> 13));
    return c ^ (c >> 16);
}

// ------------------------------------------------------------------------------------------
// AES-128 OFB (data = data XOR E(iv), E(E(iv)), ...), with Windows' AES
// ------------------------------------------------------------------------------------------
inline bool aes_ofb(uint8_t* data, size_t n, const uint8_t key_iv[32]) {
    BCRYPT_ALG_HANDLE alg = nullptr;
    BCRYPT_KEY_HANDLE key = nullptr;
    bool ok = false;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_AES_ALGORITHM, nullptr, 0) == 0 &&
        BCryptSetProperty(alg, BCRYPT_CHAINING_MODE, (PUCHAR)BCRYPT_CHAIN_MODE_ECB, sizeof(BCRYPT_CHAIN_MODE_ECB), 0) == 0 &&
        BCryptGenerateSymmetricKey(alg, &key, nullptr, 0, (PUCHAR)key_iv, 16, 0) == 0) {
        uint8_t block[16];
        memcpy(block, key_iv + 16, 16);
        ok = true;
        for (size_t i = 0; i < n; i += 16) {
            ULONG got = 0;
            if (BCryptEncrypt(key, block, 16, nullptr, nullptr, 0, block, 16, &got, 0) != 0 || got != 16) { ok = false; break; }
            const size_t m = n - i < 16 ? n - i : 16;
            for (size_t j = 0; j < m; j++) data[i + j] ^= block[j];
        }
    }
    if (key) BCryptDestroyKey(key);
    if (alg) BCryptCloseAlgorithmProvider(alg, 0);
    return ok;
}

// ------------------------------------------------------------------------------------------
// files
// ------------------------------------------------------------------------------------------
struct File {
    std::vector<uint8_t> raw;
    uint64_t data_len = 0;            // length of the decrypted data (from the footer)
    std::vector<size_t> slices;       // each slice's data length (multiple of 16 KiB)
    uint64_t state = 0;               // cipher state after laying out the slices (before the Steam ID)
    uint64_t mask = 0;                // keystream of the first 8 header bytes, to test Steam IDs with
};

// false (and why) if this isn't an encrypted save in the expected format
inline bool parse(std::vector<uint8_t> raw, File& f, std::string& why) {
    f = File{};
    if (raw.size() < HEAD + FOOT + SLICE_HEAD || raw.size() % 4) { why = "not an encrypted save (size)"; return false; }
    const uint32_t flavor = rd32(&raw[8]);
    if (rd32(&raw[0]) != DSSS || (flavor != 0x10 && flavor != 0x18)) { why = "not an encrypted save (header)"; return false; }
    const size_t foot = raw.size() - FOOT;
    if (signature(raw.data(), raw.size() / 4 - 1) != rd32(&raw[raw.size() - 4])) { why = "the file's signature doesn't match (damaged file)"; return false; }
    f.data_len = rd64(&raw[foot + 0x80]);
    if (f.data_len == 0 || f.data_len > 0x7FFFFFFF) { why = "unexpected data length"; return false; }
    uint64_t s = WILDS_SEED, left = f.data_len, total = 0;
    for (uint64_t i = 0, laps = (f.data_len >> 14) + 1; i < laps; i++) {
        if (left > 0) {
            const size_t len = (size_t)((s & 7) + 1) * SLICE_UNIT;
            f.slices.push_back(len);
            total += len + SLICE_HEAD;
            left = left >= len ? left - len : 0;
        }
        s = splitmix(s);
    }
    if (left != 0 || HEAD + total + FOOT != raw.size()) { why = "the slices don't fit the file (another game or version?)"; return false; }
    f.state = s;
    f.mask = rd64(&raw[HEAD]) ^ header_key().w[0];
    f.raw = std::move(raw);
    return true;
}

// the first header bytes' keystream for a cipher state + Steam ID
inline uint64_t mask_for(uint64_t s) {
    for (int i = 0; i < 16; i++) s = splitmix(s);
    uint64_t out = 0;
    for (int i = 0; i < 8; i++) { s = splitmix(s); out |= (s & 0xFF) << (8 * i); }
    return out;
}

// quick test: was this file written under that Steam ID? (a 64-bit match: no false positives in practice)
inline bool made_by(const File& f, uint64_t steam_id) { return mask_for(f.state + user_key(steam_id)) == f.mask; }

// a decrypted file: each slice's data after the other (padding of the last slice included), and
// the last 8 bytes of each slice header (MandarinJuice writes SplitMix64(bytes left) there; the
// game writes something else, so a re-signed file keeps the game's value)
struct Plain {
    std::vector<uint8_t> data;
    std::vector<uint64_t> tail;
};

// decrypt every slice with steam_id and check it fully (both key parts of all 4 keys, checksums)
inline bool decrypt(const File& f, uint64_t steam_id, Plain& out, std::string& why) {
    out = Plain{};
    std::vector<uint8_t>& plain = out.data;
    uint64_t s = f.state + user_key(steam_id);
    const Big pk = personal_key(steam_id);
    size_t pos = HEAD;
    uint64_t left = f.data_len;
    for (size_t n = 0; n < f.slices.size(); n++) {
        uint8_t key[32], hdr[SLICE_HEAD];
        for (int i = 0; i < 16; i++) { s = splitmix(s); key[i] = (uint8_t)s; key[16 + i] = (uint8_t)(s >> 8); }
        memcpy(hdr, &f.raw[pos], SLICE_HEAD);
        for (size_t i = 0; i < SLICE_HEAD; i++) { s = splitmix(s); hdr[i] ^= (uint8_t)s; }
        for (int k = 0; k < 4; k++) {
            Big part = big((const uint64_t*)(hdr + k * 128), 8), d = big((const uint64_t*)(hdr + k * 128 + 64), 8), q, r;
            if (!big_eq(part, header_key())) { why = "wrong Steam ID (slice header)"; return false; }
            big_divmod(d, pk, q, r);
            if (big_bits(r) || big_bits(q) > 64 || q.w[0] != rd64(key + 8 * k)) { why = "wrong Steam ID (slice key)"; return false; }
        }
        const size_t len = f.slices[n], used = (size_t)(left < len ? left : len);
        const size_t at = plain.size();
        plain.insert(plain.end(), f.raw.begin() + pos + SLICE_HEAD, f.raw.begin() + pos + SLICE_HEAD + len);
        if (!aes_ofb(&plain[at], len, key)) { why = "AES failed"; return false; }
        if (slice_checksum(&plain[at], used) != rd64(hdr + 512)) { why = "slice checksum doesn't match"; return false; }
        out.tail.push_back(rd64(hdr + 520));
        left -= used;
        pos += SLICE_HEAD + len;
    }
    return true;
}

// encrypt plain (from decrypt) for steam_id into the layout of f (header, footer salt kept)
inline bool encrypt(const File& f, const Plain& p, uint64_t steam_id, std::vector<uint8_t>& out, std::string& why) {
    const std::vector<uint8_t>& plain = p.data;
    if (p.tail.size() != f.slices.size()) { why = "slice count mismatch"; return false; }
    out = f.raw;
    uint64_t s = f.state + user_key(steam_id);
    const Big pk = personal_key(steam_id);
    size_t pos = HEAD, at = 0;
    uint64_t left = f.data_len;
    for (size_t n = 0; n < f.slices.size(); n++) {
        const size_t len = f.slices[n], used = (size_t)(left < len ? left : len);
        uint8_t key[32], hdr[SLICE_HEAD] = {};
        for (int i = 0; i < 16; i++) { s = splitmix(s); key[i] = (uint8_t)s; key[16 + i] = (uint8_t)(s >> 8); }
        for (int k = 0; k < 4; k++) {
            Big d;
            if (!big_mul(pk, big(rd64(key + 8 * k)), d) || big_bits(d) > 512) { why = "key part too large"; return false; }
            memcpy(hdr + k * 128, header_key().w, 64);
            memcpy(hdr + k * 128 + 64, d.w, 64);
        }
        wr64(hdr + 512, slice_checksum(&plain[at], used));
        wr64(hdr + 520, p.tail[n]);
        for (size_t i = 0; i < SLICE_HEAD; i++) { s = splitmix(s); hdr[i] ^= (uint8_t)s; }
        memcpy(&out[pos], hdr, SLICE_HEAD);
        memcpy(&out[pos + SLICE_HEAD], &plain[at], len);
        if (!aes_ofb(&out[pos + SLICE_HEAD], len, key)) { why = "AES failed"; return false; }
        left -= used;
        at += len;
        pos += SLICE_HEAD + len;
    }
    wr32(&out[out.size() - 4], signature(out.data(), out.size() / 4 - 1));
    return true;
}

// the file written under `from`, rewritten for `to`; checked by decrypting the result again
inline bool resign(const File& f, uint64_t from, uint64_t to, std::vector<uint8_t>& out, std::string& why) {
    Plain plain, again;
    if (!decrypt(f, from, plain, why)) return false;
    if (!encrypt(f, plain, to, out, why)) return false;
    File g;
    if (!parse(out, g, why) || !made_by(g, to) || !decrypt(g, to, again, why) || again.data != plain.data || again.tail != plain.tail) {
        if (why.empty()) why = "the re-signed file didn't check out";
        return false;
    }
    return true;
}

// which Steam account wrote f: tries all 2^32 account numbers (seconds to a minute or so).
// progress (0..1000) is updated as it goes. 0 = not found.
inline uint64_t find_owner(const File& f, unsigned threads, std::atomic<int>* progress = nullptr) {
    constexpr uint64_t CHUNK = 1ull << 24, TOTAL = 1ull << 32, CHUNKS = TOTAL / CHUNK;
    std::atomic<uint64_t> next{ 0 }, done{ 0 }, found{ 0 };
    // first keystream byte for the quick test
    const uint8_t first = (uint8_t)f.mask;
    auto work = [&] {
        for (;;) {
            uint64_t c = next.fetch_add(1);
            if (c >= CHUNKS || found.load()) return;
            for (uint64_t a = c * CHUNK, end = a + CHUNK; a < end; a++) {
                uint64_t s = f.state + user_key(STEAM_BASE + a);
                for (int i = 0; i < 17; i++) s = splitmix(s);
                if ((uint8_t)s != first) continue;
                if (mask_for(f.state + user_key(STEAM_BASE + a)) == f.mask) { found = STEAM_BASE + a; return; }
            }
            uint64_t d = done.fetch_add(1) + 1;
            if (progress) progress->store((int)(d * 1000 / CHUNKS));
        }
    };
    if (threads < 1) threads = 1;
    std::vector<std::thread> pool;
    for (unsigned t = 1; t < threads; t++) pool.emplace_back(work);
    work();
    for (auto& t : pool) t.join();
    return found.load();
}

} // namespace mandarin

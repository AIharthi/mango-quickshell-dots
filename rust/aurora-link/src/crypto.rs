use crate::util::csprng_bytes;

// ============================================================================
// Constant-time comparison
// ============================================================================
pub fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

// ============================================================================
// SHA-256 (FIPS 180-4)
// ============================================================================
const SHA256_K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

pub fn sha256(data: &[u8]) -> [u8; 32] {
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ];
    let bit_len = (data.len() as u64).wrapping_mul(8);
    let mut padded = Vec::with_capacity(data.len() + 72);
    padded.extend_from_slice(data);
    padded.push(0x80);
    while (padded.len() % 64) != 56 {
        padded.push(0);
    }
    padded.extend_from_slice(&bit_len.to_be_bytes());

    for block in padded.as_chunks::<64>().0 {
        let mut w = [0u32; 64];
        for (i, chunk) in block.as_chunks::<4>().0.iter().enumerate() {
            w[i] = u32::from_be_bytes(*chunk);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16]
                .wrapping_add(s0)
                .wrapping_add(w[i - 7])
                .wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let temp1 = hh
                .wrapping_add(s1)
                .wrapping_add(ch)
                .wrapping_add(SHA256_K[i])
                .wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let temp2 = s0.wrapping_add(maj);

            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(temp1);
            d = c;
            c = b;
            b = a;
            a = temp1.wrapping_add(temp2);
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
        h[5] = h[5].wrapping_add(f);
        h[6] = h[6].wrapping_add(g);
        h[7] = h[7].wrapping_add(hh);
    }

    let mut out = [0u8; 32];
    for (i, word) in h.iter().enumerate() {
        out[i * 4..i * 4 + 4].copy_from_slice(&word.to_be_bytes());
    }
    out
}

// ============================================================================
// SHA-512 (FIPS 180-4)
// ============================================================================
const SHA512_K: [u64; 80] = [
    0x428a2f98d728ae22,
    0x7137449123ef65cd,
    0xb5c0fbcfec4d3b2f,
    0xe9b5dba58189dbbc,
    0x3956c25bf348b538,
    0x59f111f1b605d019,
    0x923f82a4af194f9b,
    0xab1c5ed5da6d8118,
    0xd807aa98a3030242,
    0x12835b0145706fbe,
    0x243185be4ee4b28c,
    0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f,
    0x80deb1fe3b1696b1,
    0x9bdc06a725c71235,
    0xc19bf174cf692694,
    0xe49b69c19ef14ad2,
    0xefbe4786384f25e3,
    0x0fc19dc68b8cd5b5,
    0x240ca1cc77ac9c65,
    0x2de92c6f592b0275,
    0x4a7484aa6ea6e483,
    0x5cb0a9dcbd41fbd4,
    0x76f988da831153b5,
    0x983e5152ee66dfab,
    0xa831c66d2db43210,
    0xb00327c898fb213f,
    0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2,
    0xd5a79147930aa725,
    0x06ca6351e003826f,
    0x142929670a0e6e70,
    0x27b70a8546d22ffc,
    0x2e1b21385c26c926,
    0x4d2c6dfc5ac42aed,
    0x53380d139d95b3df,
    0x650a73548baf63de,
    0x766a0abb3c77b2a8,
    0x81c2c92e47edaee6,
    0x92722c851482353b,
    0xa2bfe8a14cf10364,
    0xa81a664bbc423001,
    0xc24b8b70d0f89791,
    0xc76c51a30654be30,
    0xd192e819d6ef5218,
    0xd69906245565a910,
    0xf40e35855771202a,
    0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8,
    0x1e376c085141ab53,
    0x2748774cdf8eeb99,
    0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63,
    0x4ed8aa4ae3418acb,
    0x5b9cca4f7763e373,
    0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc,
    0x78a5636f43172f60,
    0x84c87814a1f0ab72,
    0x8cc702081a6439ec,
    0x90befffa23631e28,
    0xa4506cebde82bde9,
    0xbef9a3f7b2c67915,
    0xc67178f2e372532b,
    0xca273eceea26619c,
    0xd186b8c721c0c207,
    0xeada7dd6cde0eb1e,
    0xf57d4f7fee6ed178,
    0x06f067aa72176fba,
    0x0a637dc5a2c898a6,
    0x113f9804bef90dae,
    0x1b710b35131c471b,
    0x28db77f523047d84,
    0x32caab7b40c72493,
    0x3c9ebe0a15c9bebc,
    0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6,
    0x597f299cfc657e2a,
    0x5fcb6fab3ad6faec,
    0x6c44198c4a475817,
];

pub fn sha512(data: &[u8]) -> [u8; 64] {
    let mut h: [u64; 8] = [
        0x6a09e667f3bcc908,
        0xbb67ae8584caa73b,
        0x3c6ef372fe94f82b,
        0xa54ff53a5f1d36f1,
        0x510e527fade682d1,
        0x9b05688c2b3e6c1f,
        0x1f83d9abfb41bd6b,
        0x5be0cd19137e2179,
    ];
    let bit_len = (data.len() as u128).wrapping_mul(8);
    let mut padded = Vec::with_capacity(data.len() + 144);
    padded.extend_from_slice(data);
    padded.push(0x80);
    while (padded.len() % 128) != 112 {
        padded.push(0);
    }
    padded.extend_from_slice(&bit_len.to_be_bytes());

    for block in padded.as_chunks::<128>().0 {
        let mut w = [0u64; 80];
        for (i, chunk) in block.as_chunks::<8>().0.iter().enumerate() {
            w[i] = u64::from_be_bytes(*chunk);
        }
        for i in 16..80 {
            let s0 = w[i - 15].rotate_right(1) ^ w[i - 15].rotate_right(8) ^ (w[i - 15] >> 7);
            let s1 = w[i - 2].rotate_right(19) ^ w[i - 2].rotate_right(61) ^ (w[i - 2] >> 6);
            w[i] = w[i - 16]
                .wrapping_add(s0)
                .wrapping_add(w[i - 7])
                .wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..80 {
            let s1 = e.rotate_right(14) ^ e.rotate_right(18) ^ e.rotate_right(41);
            let ch = (e & f) ^ ((!e) & g);
            let temp1 = hh
                .wrapping_add(s1)
                .wrapping_add(ch)
                .wrapping_add(SHA512_K[i])
                .wrapping_add(w[i]);
            let s0 = a.rotate_right(28) ^ a.rotate_right(34) ^ a.rotate_right(39);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let temp2 = s0.wrapping_add(maj);

            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(temp1);
            d = c;
            c = b;
            b = a;
            a = temp1.wrapping_add(temp2);
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
        h[5] = h[5].wrapping_add(f);
        h[6] = h[6].wrapping_add(g);
        h[7] = h[7].wrapping_add(hh);
    }

    let mut out = [0u8; 64];
    for (i, word) in h.iter().enumerate() {
        out[i * 8..i * 8 + 8].copy_from_slice(&word.to_be_bytes());
    }
    out
}

// ============================================================================
// HMAC-SHA256 & HKDF-SHA256 (RFC 5869)
// ============================================================================
pub fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
    let mut k_pad = [0u8; 64];
    if key.len() > 64 {
        let hashed = sha256(key);
        k_pad[..32].copy_from_slice(&hashed);
    } else {
        k_pad[..key.len()].copy_from_slice(key);
    }

    let mut inner = Vec::with_capacity(64 + data.len());
    for b in k_pad {
        inner.push(b ^ 0x36);
    }
    inner.extend_from_slice(data);
    let inner_hash = sha256(&inner);

    let mut outer = Vec::with_capacity(64 + 32);
    for b in k_pad {
        outer.push(b ^ 0x5c);
    }
    outer.extend_from_slice(&inner_hash);
    sha256(&outer)
}

pub fn hkdf_sha256(salt: &[u8], ikm: &[u8], info: &[u8], out_len: usize) -> Vec<u8> {
    let actual_salt = if salt.is_empty() {
        [0u8; 32].as_slice()
    } else {
        salt
    };
    let prk = hmac_sha256(actual_salt, ikm);
    let mut okm = Vec::with_capacity(out_len);
    let mut t = Vec::new();
    let mut counter: u8 = 1;
    while okm.len() < out_len {
        let mut msg = Vec::with_capacity(t.len() + info.len() + 1);
        msg.extend_from_slice(&t);
        msg.extend_from_slice(info);
        msg.push(counter);
        let block = hmac_sha256(&prk, &msg);
        t = block.to_vec();
        let take = (out_len - okm.len()).min(32);
        okm.extend_from_slice(&block[..take]);
        counter = counter.wrapping_add(1);
    }
    okm
}

// ============================================================================
// AES-256-CBC + PKCS#7 (FIPS 197)
// ============================================================================
const SBOX: [u8; 256] = [
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
];

const INV_SBOX: [u8; 256] = [
    0x52, 0x09, 0x6a, 0xd5, 0x30, 0x36, 0xa5, 0x38, 0xbf, 0x40, 0xa3, 0x9e, 0x81, 0xf3, 0xd7, 0xfb,
    0x7c, 0xe3, 0x39, 0x82, 0x9b, 0x2f, 0xff, 0x87, 0x34, 0x8e, 0x43, 0x44, 0xc4, 0xde, 0xe9, 0xcb,
    0x54, 0x7b, 0x94, 0x32, 0xa6, 0xc2, 0x23, 0x3d, 0xee, 0x4c, 0x95, 0x0b, 0x42, 0xfa, 0xc3, 0x4e,
    0x08, 0x2e, 0xa1, 0x66, 0x28, 0xd9, 0x24, 0xb2, 0x76, 0x5b, 0xa2, 0x49, 0x6d, 0x8b, 0xd1, 0x25,
    0x72, 0xf8, 0xf6, 0x64, 0x86, 0x68, 0x98, 0x16, 0xd4, 0xa4, 0x5c, 0xcc, 0x5d, 0x65, 0xb6, 0x92,
    0x6c, 0x70, 0x48, 0x50, 0xfd, 0xed, 0xb9, 0xda, 0x5e, 0x15, 0x46, 0x57, 0xa7, 0x8d, 0x9d, 0x84,
    0x90, 0xd8, 0xab, 0x00, 0x8c, 0xbc, 0xd3, 0x0a, 0xf7, 0xe4, 0x58, 0x05, 0xb8, 0xb3, 0x45, 0x06,
    0xd0, 0x2c, 0x1e, 0x8f, 0xca, 0x3f, 0x0f, 0x02, 0xc1, 0xaf, 0xbd, 0x03, 0x01, 0x13, 0x8a, 0x6b,
    0x3a, 0x91, 0x11, 0x41, 0x4f, 0x67, 0xdc, 0xea, 0x97, 0xf2, 0xcf, 0xce, 0xf0, 0xb4, 0xe6, 0x73,
    0x96, 0xac, 0x74, 0x22, 0xe7, 0xad, 0x35, 0x85, 0xe2, 0xf9, 0x37, 0xe8, 0x1c, 0x75, 0xdf, 0x6e,
    0x47, 0xf1, 0x1a, 0x71, 0x1d, 0x29, 0xc5, 0x89, 0x6f, 0xb7, 0x62, 0x0e, 0xaa, 0x18, 0xbe, 0x1b,
    0xfc, 0x56, 0x3e, 0x4b, 0xc6, 0xd2, 0x79, 0x20, 0x9a, 0xdb, 0xc0, 0xfe, 0x78, 0xcd, 0x5a, 0xf4,
    0x1f, 0xdd, 0xa8, 0x33, 0x88, 0x07, 0xc7, 0x31, 0xb1, 0x12, 0x10, 0x59, 0x27, 0x80, 0xec, 0x5f,
    0x60, 0x51, 0x7f, 0xa9, 0x19, 0xb5, 0x4a, 0x0d, 0x2d, 0xe5, 0x7a, 0x9f, 0x93, 0xc9, 0x9c, 0xef,
    0xa0, 0xe0, 0x3b, 0x4d, 0xae, 0x2a, 0xf5, 0xb0, 0xc8, 0xeb, 0xbb, 0x3c, 0x83, 0x53, 0x99, 0x61,
    0x17, 0x2b, 0x04, 0x7e, 0xba, 0x77, 0xd6, 0x26, 0xe1, 0x69, 0x14, 0x63, 0x55, 0x21, 0x0c, 0x7d,
];

const RCON: [u8; 8] = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80];

fn xtime(x: u8) -> u8 {
    let hi = x >> 7;
    (x << 1) ^ (0x1b & (0u8.wrapping_sub(hi)))
}

fn gf_mul(mut a: u8, mut b: u8) -> u8 {
    let mut p = 0u8;
    for _ in 0..8 {
        if (b & 1) != 0 {
            p ^= a;
        }
        a = xtime(a);
        b >>= 1;
    }
    p
}

fn aes256_expand_key(key: &[u8; 32]) -> [[u8; 16]; 15] {
    let mut w = [[0u8; 4]; 60];
    for i in 0..8 {
        w[i] = [key[i * 4], key[i * 4 + 1], key[i * 4 + 2], key[i * 4 + 3]];
    }
    for i in 8..60 {
        let mut temp = w[i - 1];
        if i % 8 == 0 {
            temp = [
                SBOX[temp[1] as usize] ^ RCON[(i / 8) - 1],
                SBOX[temp[2] as usize],
                SBOX[temp[3] as usize],
                SBOX[temp[0] as usize],
            ];
        } else if i % 8 == 4 {
            temp = [
                SBOX[temp[0] as usize],
                SBOX[temp[1] as usize],
                SBOX[temp[2] as usize],
                SBOX[temp[3] as usize],
            ];
        }
        for j in 0..4 {
            w[i][j] = w[i - 8][j] ^ temp[j];
        }
    }
    let mut rk = [[0u8; 16]; 15];
    for r in 0..15 {
        for c in 0..4 {
            rk[r][c * 4..c * 4 + 4].copy_from_slice(&w[r * 4 + c]);
        }
    }
    rk
}

fn aes256_encrypt_block(rk: &[[u8; 16]; 15], block: &[u8; 16]) -> [u8; 16] {
    let mut s = *block;
    for i in 0..16 {
        s[i] ^= rk[0][i];
    }
    for (round, rk_round) in rk.iter().enumerate().take(15).skip(1) {
        for b in &mut s {
            *b = SBOX[*b as usize];
        }
        // ShiftRows (column-major: row r, col c => index c*4 + r)
        s.swap(1, 5);
        s.swap(5, 9);
        s.swap(9, 13);
        s.swap(2, 10);
        s.swap(6, 14);
        s.swap(3, 15);
        s.swap(15, 11);
        s.swap(11, 7);
        if round < 14 {
            for c in 0..4 {
                let idx = c * 4;
                let (a0, a1, a2, a3) = (s[idx], s[idx + 1], s[idx + 2], s[idx + 3]);
                s[idx] = gf_mul(a0, 2) ^ gf_mul(a1, 3) ^ a2 ^ a3;
                s[idx + 1] = a0 ^ gf_mul(a1, 2) ^ gf_mul(a2, 3) ^ a3;
                s[idx + 2] = a0 ^ a1 ^ gf_mul(a2, 2) ^ gf_mul(a3, 3);
                s[idx + 3] = gf_mul(a0, 3) ^ a1 ^ a2 ^ gf_mul(a3, 2);
            }
        }
        for i in 0..16 {
            s[i] ^= rk_round[i];
        }
    }
    s
}

fn aes256_decrypt_block(rk: &[[u8; 16]; 15], block: &[u8; 16]) -> [u8; 16] {
    let mut s = *block;
    for i in 0..16 {
        s[i] ^= rk[14][i];
    }
    for round in (0..14).rev() {
        // InvShiftRows
        s.swap(13, 9);
        s.swap(9, 5);
        s.swap(5, 1);
        s.swap(2, 10);
        s.swap(6, 14);
        s.swap(7, 11);
        s.swap(11, 15);
        s.swap(15, 3);
        for b in &mut s {
            *b = INV_SBOX[*b as usize];
        }
        for i in 0..16 {
            s[i] ^= rk[round][i];
        }
        if round > 0 {
            for c in 0..4 {
                let idx = c * 4;
                let (a0, a1, a2, a3) = (s[idx], s[idx + 1], s[idx + 2], s[idx + 3]);
                s[idx] = gf_mul(a0, 0x0e) ^ gf_mul(a1, 0x0b) ^ gf_mul(a2, 0x0d) ^ gf_mul(a3, 0x09);
                s[idx + 1] =
                    gf_mul(a0, 0x09) ^ gf_mul(a1, 0x0e) ^ gf_mul(a2, 0x0b) ^ gf_mul(a3, 0x0d);
                s[idx + 2] =
                    gf_mul(a0, 0x0d) ^ gf_mul(a1, 0x09) ^ gf_mul(a2, 0x0e) ^ gf_mul(a3, 0x0b);
                s[idx + 3] =
                    gf_mul(a0, 0x0b) ^ gf_mul(a1, 0x0d) ^ gf_mul(a2, 0x09) ^ gf_mul(a3, 0x0e);
            }
        }
    }
    s
}

pub fn aes256_cbc_encrypt(key: &[u8; 32], iv: &[u8; 16], pt: &[u8]) -> Vec<u8> {
    let rk = aes256_expand_key(key);
    let pad_len = 16 - (pt.len() % 16);
    let mut padded = Vec::with_capacity(pt.len() + pad_len);
    padded.extend_from_slice(pt);
    padded.resize(pt.len() + pad_len, pad_len as u8);

    let mut out = Vec::with_capacity(padded.len());
    let mut prev = *iv;
    for chunk in padded.as_chunks::<16>().0 {
        let mut blk = [0u8; 16];
        for i in 0..16 {
            blk[i] = chunk[i] ^ prev[i];
        }
        let enc = aes256_encrypt_block(&rk, &blk);
        out.extend_from_slice(&enc);
        prev = enc;
    }
    out
}

pub fn aes256_cbc_decrypt(key: &[u8; 32], iv: &[u8; 16], ct: &[u8]) -> Result<Vec<u8>, String> {
    if ct.is_empty() || !ct.len().is_multiple_of(16) {
        return Err("Invalid AES-256-CBC ciphertext length".to_string());
    }
    let rk = aes256_expand_key(key);
    let mut out = Vec::with_capacity(ct.len());
    let mut prev = *iv;
    for chunk in ct.as_chunks::<16>().0 {
        let blk = *chunk;
        let dec = aes256_decrypt_block(&rk, &blk);
        for i in 0..16 {
            out.push(dec[i] ^ prev[i]);
        }
        prev = blk;
    }
    let pad = *out.last().unwrap_or(&0) as usize;
    if pad == 0 || pad > 16 || pad > out.len() {
        return Err("Invalid PKCS#7 padding".to_string());
    }
    let split = out.len() - pad;
    for &b in &out[split..] {
        if b as usize != pad {
            return Err("Invalid PKCS#7 padding bytes".to_string());
        }
    }
    out.truncate(split);
    Ok(out)
}

// ============================================================================
// NIST P-256 (secp256r1) ECDH in Montgomery Representation (CIOS)
// ============================================================================
type Fe = [u64; 4]; // Little-endian 64-bit limbs in Montgomery form mod P

const P256_P: Fe = [
    0xffffffffffffffff,
    0x00000000ffffffff,
    0x0000000000000000,
    0xffffffff00000001,
];

const P256_N: Fe = [
    0xf3b9cac2fc632551,
    0xbce6faada7179e84,
    0xffffffffffffffff,
    0xffffffff00000000,
];

// R mod P = 2^256 mod P
const P256_ONE_MONT: Fe = [
    0x0000000000000001,
    0xffffffff00000000,
    0xffffffffffffffff,
    0x00000000fffffffe,
];

// R^2 mod P = 2^512 mod P
const P256_R2: Fe = [
    0x0000000000000003,
    0xfffffffbffffffff,
    0xfffffffffffffffe,
    0x00000004fffffffd,
];

const P256_B_BE: [u8; 32] = [
    0x5a, 0xc6, 0x35, 0xd8, 0xaa, 0x3a, 0x93, 0xe7, 0xb3, 0xeb, 0xbd, 0x55, 0x76, 0x98, 0x86, 0xbc,
    0x65, 0x1d, 0x06, 0xb0, 0xcc, 0x53, 0xb0, 0xf6, 0x3b, 0xce, 0x3c, 0x3e, 0x27, 0xd2, 0x60, 0x4b,
];

const P256_GX_BE: [u8; 32] = [
    0x6b, 0x17, 0xd1, 0xf2, 0xe1, 0x2c, 0x42, 0x47, 0xf8, 0xbc, 0xe6, 0xe5, 0x63, 0xa4, 0x40, 0xf2,
    0x77, 0x03, 0x7d, 0x81, 0x2d, 0xeb, 0x33, 0xa0, 0xf4, 0xa1, 0x39, 0x45, 0xd8, 0x98, 0xc2, 0x96,
];

const P256_GY_BE: [u8; 32] = [
    0x4f, 0xe3, 0x42, 0xe2, 0xfe, 0x1a, 0x7f, 0x9b, 0x8e, 0xe7, 0xeb, 0x4a, 0x7c, 0x0f, 0x9e, 0x16,
    0x2b, 0xce, 0x33, 0x57, 0x6b, 0x31, 0x5e, 0xce, 0xcb, 0xb6, 0x40, 0x68, 0x37, 0xbf, 0x51, 0xf5,
];

fn u256_cmp(a: &Fe, b: &Fe) -> core::cmp::Ordering {
    for i in (0..4).rev() {
        if a[i] != b[i] {
            return a[i].cmp(&b[i]);
        }
    }
    core::cmp::Ordering::Equal
}

fn u256_sub_raw(a: &Fe, b: &Fe) -> (Fe, u64) {
    let mut out = [0u64; 4];
    let mut borrow = 0u128;
    for i in 0..4 {
        let diff = (a[i] as u128)
            .wrapping_sub(b[i] as u128)
            .wrapping_sub(borrow);
        out[i] = diff as u64;
        borrow = (diff >> 127) & 1;
    }
    (out, borrow as u64)
}

fn u256_add_raw(a: &Fe, b: &Fe) -> (Fe, u64) {
    let mut out = [0u64; 4];
    let mut carry = 0u128;
    for i in 0..4 {
        let sum = (a[i] as u128) + (b[i] as u128) + carry;
        out[i] = sum as u64;
        carry = sum >> 64;
    }
    (out, carry as u64)
}

fn fe_add(a: &Fe, b: &Fe) -> Fe {
    let (sum, carry) = u256_add_raw(a, b);
    if carry != 0 || u256_cmp(&sum, &P256_P) != core::cmp::Ordering::Less {
        u256_sub_raw(&sum, &P256_P).0
    } else {
        sum
    }
}

fn fe_sub(a: &Fe, b: &Fe) -> Fe {
    let (diff, borrow) = u256_sub_raw(a, b);
    if borrow != 0 {
        u256_add_raw(&diff, &P256_P).0
    } else {
        diff
    }
}

/// CIOS Montgomery multiplication: returns a * b * R^-1 mod P.
/// Since P[0] = 0xFFFF_FFFF_FFFF_FFFF = -1 mod 2^64, -P^-1 mod 2^64 = 1!
fn fe_mul(a: &Fe, b: &Fe) -> Fe {
    let mut t = [0u64; 6];
    for ai in a {
        let mut c = 0u128;
        for j in 0..4 {
            let uv = (t[j] as u128) + (*ai as u128) * (b[j] as u128) + c;
            t[j] = uv as u64;
            c = uv >> 64;
        }
        let uv = (t[4] as u128) + c;
        t[4] = uv as u64;
        t[5] = (uv >> 64) as u64;

        let m = t[0]; // m = t[0] * (-P^-1 mod 2^64) = t[0] * 1 mod 2^64
        let uv0 = (t[0] as u128) + (m as u128) * (P256_P[0] as u128);
        c = uv0 >> 64;
        for j in 1..4 {
            let uv = (t[j] as u128) + (m as u128) * (P256_P[j] as u128) + c;
            t[j - 1] = uv as u64;
            c = uv >> 64;
        }
        let uv4 = (t[4] as u128) + c;
        t[3] = uv4 as u64;
        t[4] = t[5].wrapping_add((uv4 >> 64) as u64);
        t[5] = 0;
    }
    let res = [t[0], t[1], t[2], t[3]];
    if t[4] != 0 || u256_cmp(&res, &P256_P) != core::cmp::Ordering::Less {
        u256_sub_raw(&res, &P256_P).0
    } else {
        res
    }
}

fn fe_sqr(a: &Fe) -> Fe {
    fe_mul(a, a)
}

fn fe_from_be(be: &[u8; 32]) -> Fe {
    let raw = [
        u64::from_be_bytes([
            be[24], be[25], be[26], be[27], be[28], be[29], be[30], be[31],
        ]),
        u64::from_be_bytes([
            be[16], be[17], be[18], be[19], be[20], be[21], be[22], be[23],
        ]),
        u64::from_be_bytes([be[8], be[9], be[10], be[11], be[12], be[13], be[14], be[15]]),
        u64::from_be_bytes([be[0], be[1], be[2], be[3], be[4], be[5], be[6], be[7]]),
    ];
    fe_mul(&raw, &P256_R2)
}

fn fe_to_be(a: &Fe) -> [u8; 32] {
    let std_form = fe_mul(a, &[1, 0, 0, 0]);
    let mut out = [0u8; 32];
    out[0..8].copy_from_slice(&std_form[3].to_be_bytes());
    out[8..16].copy_from_slice(&std_form[2].to_be_bytes());
    out[16..24].copy_from_slice(&std_form[1].to_be_bytes());
    out[24..32].copy_from_slice(&std_form[0].to_be_bytes());
    out
}

fn fe_is_zero(a: &Fe) -> bool {
    a[0] == 0 && a[1] == 0 && a[2] == 0 && a[3] == 0
}

fn fe_inv(a: &Fe) -> Fe {
    // a^(p-2) mod p; p - 2 = FFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFD
    let (p_minus_2, _) = u256_sub_raw(&P256_P, &[2, 0, 0, 0]);
    let mut res = P256_ONE_MONT;
    let mut base = *a;
    for limb in p_minus_2 {
        for bit in 0..64 {
            if ((limb >> bit) & 1) != 0 {
                res = fe_mul(&res, &base);
            }
            base = fe_sqr(&base);
        }
    }
    res
}

#[derive(Clone, Copy)]
struct JacPoint {
    x: Fe,
    y: Fe,
    z: Fe,
}

impl JacPoint {
    fn infinity() -> Self {
        Self {
            x: P256_ONE_MONT,
            y: P256_ONE_MONT,
            z: [0; 4],
        }
    }

    fn is_infinity(&self) -> bool {
        fe_is_zero(&self.z)
    }
}

fn point_double(p: &JacPoint) -> JacPoint {
    if p.is_infinity() || fe_is_zero(&p.y) {
        return JacPoint::infinity();
    }
    // Since a = -3: M = 3*(X - Z^2)*(X + Z^2)
    let z2 = fe_sqr(&p.z);
    let m = {
        let xpz2 = fe_add(&p.x, &z2);
        let xmz2 = fe_sub(&p.x, &z2);
        let t = fe_mul(&xpz2, &xmz2);
        fe_add(&fe_add(&t, &t), &t)
    };
    let y2 = fe_sqr(&p.y);
    let s = {
        let xy2 = fe_mul(&p.x, &y2);
        let xy2_2 = fe_add(&xy2, &xy2);
        fe_add(&xy2_2, &xy2_2)
    };
    let x3 = fe_sub(&fe_sqr(&m), &fe_add(&s, &s));
    let y4 = fe_sqr(&y2);
    let y4_2 = fe_add(&y4, &y4);
    let y4_4 = fe_add(&y4_2, &y4_2);
    let y4_8 = fe_add(&y4_4, &y4_4);
    let y3 = fe_sub(&fe_mul(&m, &fe_sub(&s, &x3)), &y4_8);
    let yz = fe_mul(&p.y, &p.z);
    let z3 = fe_add(&yz, &yz);
    JacPoint {
        x: x3,
        y: y3,
        z: z3,
    }
}

fn point_add(p: &JacPoint, q: &JacPoint) -> JacPoint {
    if p.is_infinity() {
        return *q;
    }
    if q.is_infinity() {
        return *p;
    }
    let z1z1 = fe_sqr(&p.z);
    let z2z2 = fe_sqr(&q.z);
    let u1 = fe_mul(&p.x, &z2z2);
    let u2 = fe_mul(&q.x, &z1z1);
    let s1 = fe_mul(&p.y, &fe_mul(&q.z, &z2z2));
    let s2 = fe_mul(&q.y, &fe_mul(&p.z, &z1z1));

    if u1 == u2 {
        if s1 == s2 {
            return point_double(p);
        }
        return JacPoint::infinity();
    }
    let h = fe_sub(&u2, &u1);
    let r = fe_sub(&s2, &s1);
    let h2 = fe_sqr(&h);
    let h3 = fe_mul(&h, &h2);
    let u1h2 = fe_mul(&u1, &h2);
    let x3 = fe_sub(&fe_sub(&fe_sqr(&r), &h3), &fe_add(&u1h2, &u1h2));
    let y3 = fe_sub(&fe_mul(&r, &fe_sub(&u1h2, &x3)), &fe_mul(&s1, &h3));
    let z3 = fe_mul(&h, &fe_mul(&p.z, &q.z));
    JacPoint {
        x: x3,
        y: y3,
        z: z3,
    }
}

fn scalar_be_to_limbs(k: &[u8; 32]) -> Fe {
    [
        u64::from_be_bytes([k[24], k[25], k[26], k[27], k[28], k[29], k[30], k[31]]),
        u64::from_be_bytes([k[16], k[17], k[18], k[19], k[20], k[21], k[22], k[23]]),
        u64::from_be_bytes([k[8], k[9], k[10], k[11], k[12], k[13], k[14], k[15]]),
        u64::from_be_bytes([k[0], k[1], k[2], k[3], k[4], k[5], k[6], k[7]]),
    ]
}

fn scalar_mul(p: &JacPoint, k_be: &[u8; 32]) -> JacPoint {
    let k = scalar_be_to_limbs(k_be);
    let mut r = JacPoint::infinity();
    for limb_idx in (0..4).rev() {
        let limb = k[limb_idx];
        for bit in (0..64).rev() {
            r = point_double(&r);
            if ((limb >> bit) & 1) != 0 {
                r = point_add(&r, p);
            }
        }
    }
    r
}

fn jac_to_affine(p: &JacPoint) -> Result<([u8; 32], [u8; 32]), String> {
    if p.is_infinity() {
        return Err("Point at infinity".to_string());
    }
    let z_inv = fe_inv(&p.z);
    let z_inv2 = fe_sqr(&z_inv);
    let z_inv3 = fe_mul(&z_inv2, &z_inv);
    let x = fe_mul(&p.x, &z_inv2);
    let y = fe_mul(&p.y, &z_inv3);
    Ok((fe_to_be(&x), fe_to_be(&y)))
}

fn affine_valid_on_curve(x_be: &[u8; 32], y_be: &[u8; 32]) -> Result<JacPoint, String> {
    let x_raw = scalar_be_to_limbs(x_be);
    let y_raw = scalar_be_to_limbs(y_be);
    if u256_cmp(&x_raw, &P256_P) != core::cmp::Ordering::Less
        || u256_cmp(&y_raw, &P256_P) != core::cmp::Ordering::Less
    {
        return Err("P-256 coordinate out of field range".to_string());
    }
    let x = fe_from_be(x_be);
    let y = fe_from_be(y_be);
    let b = fe_from_be(&P256_B_BE);
    let lhs = fe_sqr(&y);
    let x2 = fe_sqr(&x);
    let x3 = fe_mul(&x2, &x);
    let three_x = fe_add(&fe_add(&x, &x), &x);
    let rhs = fe_add(&fe_sub(&x3, &three_x), &b);
    if lhs != rhs {
        return Err("Peer P-256 point is not on curve".to_string());
    }
    Ok(JacPoint {
        x,
        y,
        z: P256_ONE_MONT,
    })
}

pub fn p256_public_from_private(priv_be: &[u8; 32]) -> Result<([u8; 32], [u8; 32]), String> {
    let k = scalar_be_to_limbs(priv_be);
    if fe_is_zero(&k) || u256_cmp(&k, &P256_N) != core::cmp::Ordering::Less {
        return Err("Invalid P-256 scalar".to_string());
    }
    let g = JacPoint {
        x: fe_from_be(&P256_GX_BE),
        y: fe_from_be(&P256_GY_BE),
        z: P256_ONE_MONT,
    };
    let pub_pt = scalar_mul(&g, priv_be);
    jac_to_affine(&pub_pt)
}

pub fn p256_generate_keypair() -> ([u8; 32], [u8; 32], [u8; 32]) {
    loop {
        let cand = csprng_bytes(32);
        let mut priv_be = [0u8; 32];
        priv_be.copy_from_slice(&cand);
        if let Ok((x, y)) = p256_public_from_private(&priv_be) {
            return (priv_be, x, y);
        }
    }
}

pub fn p256_ecdh(
    priv_be: &[u8; 32],
    peer_x_be: &[u8; 32],
    peer_y_be: &[u8; 32],
) -> Result<[u8; 32], String> {
    let peer = affine_valid_on_curve(peer_x_be, peer_y_be)?;
    let shared = scalar_mul(&peer, priv_be);
    let (sx, _) = jac_to_affine(&shared)?;
    Ok(sx)
}

/// Encodes an unsigned 32-byte big-endian coordinate as minimal big-endian signed two's complement
/// (matches `BigInteger.toByteArray()` / `num_bigint::BigInt::to_signed_bytes_be()`).
pub fn encode_twos_complement(be32: &[u8; 32]) -> Vec<u8> {
    let mut start = 0;
    while start < 31 && be32[start] == 0 {
        start += 1;
    }
    let slice = &be32[start..];
    if (slice[0] & 0x80) != 0 {
        let mut out = Vec::with_capacity(slice.len() + 1);
        out.push(0x00);
        out.extend_from_slice(slice);
        out
    } else {
        slice.to_vec()
    }
}

pub fn decode_twos_complement(raw: &[u8]) -> Result<[u8; 32], String> {
    if raw.is_empty() {
        return Err("Empty P-256 coordinate".to_string());
    }
    let mut out = [0u8; 32];
    if raw.len() > 32 {
        let extra = raw.len() - 32;
        if raw[..extra].iter().any(|&b| b != 0) {
            return Err("P-256 coordinate exceeds 32 bytes".to_string());
        }
        out.copy_from_slice(&raw[extra..]);
    } else {
        out[32 - raw.len()..].copy_from_slice(raw);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(bytes: &[u8]) -> String {
        let mut s = String::with_capacity(bytes.len() * 2);
        for b in bytes {
            s.push_str(&format!("{b:02x}"));
        }
        s
    }

    fn unhex(s: &str) -> Vec<u8> {
        (0..s.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
            .collect()
    }

    #[test]
    fn sha256_and_sha512_vectors() {
        assert_eq!(
            hex(&sha256(b"D2D")).to_uppercase(),
            "82AA55A0D397F88346CA1CEE8D3909B95F13FA7DEB1D4AB38376B8256DA85510"
        );
        assert_eq!(
            hex(&sha256(b"SecureMessage")).to_uppercase(),
            "BF9D2A53C63616D75DB0A7165B91C1EF73E537F2427405FA23610A4BE657642E"
        );
        assert_eq!(
            hex(&sha512(b"abc")),
            "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
        );
    }

    #[test]
    fn hmac_and_hkdf_vectors() {
        // RFC 4231 Test Case 2
        let key = b"Jefe";
        let data = b"what do ya want for nothing?";
        assert_eq!(
            hex(&hmac_sha256(key, data)),
            "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
        );

        // RFC 5869 Test Case 1
        let ikm = unhex("0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b");
        let salt = unhex("000102030405060708090a0b0c");
        let info = unhex("f0f1f2f3f4f5f6f7f8f9");
        let okm = hkdf_sha256(&salt, &ikm, &info, 42);
        assert_eq!(
            hex(&okm),
            "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"
        );
    }

    #[test]
    fn aes256_cbc_nist_and_pkcs7() {
        // NIST SP 800-38A F.2.5 CBC-AES256.Encrypt first block
        let key: [u8; 32] =
            unhex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
                .try_into()
                .unwrap();
        let iv: [u8; 16] = unhex("000102030405060708090a0b0c0d0e0f")
            .try_into()
            .unwrap();
        let pt = unhex("6bc1bee22e409f96e93d7e117393172a");
        let ct = aes256_cbc_encrypt(&key, &iv, &pt);
        assert_eq!(&hex(&ct)[..32], "f58c4c04d6e5f1ba779eabfb5f7bfbd6");
        let dec = aes256_cbc_decrypt(&key, &iv, &ct).unwrap();
        assert_eq!(dec, pt);

        // Corrupt padding must fail
        let mut bad = ct.clone();
        *bad.last_mut().unwrap() ^= 0xff;
        assert!(aes256_cbc_decrypt(&key, &iv, &bad).is_err());
    }

    #[test]
    fn p256_rfc5903_ecdh_vector_and_twos_complement() {
        // RFC 5903 Section 8.1 (256-bit Random ECP Group)
        let di: [u8; 32] =
            unhex("C88F01F510D9AC3F70A292DAA2316DE544E9AAB8AFE84049C62A9C57862D1433")
                .try_into()
                .unwrap();
        let dr: [u8; 32] =
            unhex("C6EF9C5D78AE012A011164ACB377CE20C74430E3C39AB06EA404C3C42D61D398")
                .try_into()
                .unwrap();
        let (qix, qiy) = p256_public_from_private(&di).unwrap();
        let (qrx, qry) = p256_public_from_private(&dr).unwrap();
        assert_eq!(
            hex(&qix).to_uppercase(),
            "DAD0B65394221CF9B051E1FECA5787D098DFE637FC90B9EF945D0C3772581180"
        );
        assert_eq!(
            hex(&qiy).to_uppercase(),
            "5271A0461CDB8252D61F1C456FA3E59AB1F45B33ACCF5F58389E0577B8990BB3"
        );
        let z1 = p256_ecdh(&di, &qrx, &qry).unwrap();
        let z2 = p256_ecdh(&dr, &qix, &qiy).unwrap();
        assert_eq!(z1, z2);
        assert_eq!(
            hex(&z1).to_uppercase(),
            "48E72A8662C93FD00EA37D21FEE474A65967959E8E5F7F8B29CE345A184355A6"
        );

        // Off-curve point must be rejected
        let mut bad_y = qry;
        bad_y[31] ^= 1;
        assert!(p256_ecdh(&di, &qrx, &bad_y).is_err());

        // Two's complement round-trip with MSB set
        let enc = encode_twos_complement(&qix);
        assert_eq!(enc[0], 0x00);
        assert_eq!(enc.len(), 33);
        assert_eq!(decode_twos_complement(&enc).unwrap(), qix);
    }
}

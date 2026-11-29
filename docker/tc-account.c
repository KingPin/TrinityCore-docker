/*
 * tc-account: print the SRP6 salt and verifier TrinityCore 3.3.5 stores in auth.account.
 *
 * Usage: tc-account <username> [salt_hex]   (password on stdin, one line)
 * Output: <SALT_HEX> <VERIFIER_HEX> (64 uppercase hex chars each), exit 0.
 * Bad input: message on stderr, exit 2.
 *
 * Algorithm: src/common/Cryptography/Authentication/SRP6.cpp (TDB335.26091).
 *   h1 = SHA1(USER ":" PASS)            (upper-cased)
 *   x  = little_endian(SHA1(salt || h1))
 *   v  = 7^x mod N, stored as 32 bytes little-endian
 */
#include <stdio.h>
#include <string.h>

#include <openssl/bn.h>
#include <openssl/evp.h>
#include <openssl/rand.h>

#define SALT_LEN 32
#define DIGEST_LEN 20
#define VERIFIER_LEN 32
#define MAX_USER 16
#define MAX_PASS 16

static const char *N_HEX =
    "894B645E89E1535BBDAD5B8B290650530801B18EBFBF5E8FAB3C82872A3E9BB7";

static int die_usage(void)
{
    fprintf(stderr, "usage: tc-account <username> [salt_hex] < password\n");
    return 2;
}

static int valid_user(const char *s)
{
    size_t n = strlen(s);
    if (n < 1 || n > MAX_USER)
        return 0;
    for (size_t i = 0; i < n; i++) {
        char c = s[i];
        int alnum = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
        if (!alnum)
            return 0;
    }
    return 1;
}

static int valid_pass(const char *s)
{
    size_t n = strlen(s);
    if (n < 1 || n > MAX_PASS)
        return 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (c < 0x20 || c > 0x7E)
            return 0;
    }
    return 1;
}

static int hex_val(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}

static int parse_salt(const char *hex, unsigned char *out)
{
    if (strlen(hex) != 2 * SALT_LEN)
        return 0;
    for (size_t i = 0; i < SALT_LEN; i++) {
        int hi = hex_val(hex[2 * i]);
        int lo = hex_val(hex[2 * i + 1]);
        if (hi < 0 || lo < 0)
            return 0;
        out[i] = (unsigned char)((hi << 4) | lo);
    }
    return 1;
}

/* Upper-case ASCII a-z only, in place. */
static void upper_ascii(char *s)
{
    for (; *s; s++)
        if (*s >= 'a' && *s <= 'z')
            *s = (char)(*s - 'a' + 'A');
}

/* SHA1 over the concatenation of two buffers. */
static int sha1_pair(const unsigned char *a, size_t alen, const unsigned char *b, size_t blen,
                     unsigned char *out)
{
    unsigned int outlen = 0;
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int ok = ctx && EVP_DigestInit_ex(ctx, EVP_sha1(), NULL) && EVP_DigestUpdate(ctx, a, alen)
             && EVP_DigestUpdate(ctx, b, blen) && EVP_DigestFinal_ex(ctx, out, &outlen);
    EVP_MD_CTX_free(ctx);
    return ok && outlen == DIGEST_LEN;
}

static int compute(const char *user, const char *pass, const unsigned char *salt,
                   unsigned char *verifier)
{
    unsigned char h1[DIGEST_LEN], xd[DIGEST_LEN];
    char ident[MAX_USER + 1 + MAX_PASS + 1];
    int ok = 0;
    BN_CTX *bctx = BN_CTX_new();
    BIGNUM *N = BN_new(), *g = BN_new(), *x = BN_new(), *v = BN_new();

    snprintf(ident, sizeof ident, "%s:%s", user, pass);
    if (!bctx || !N || !g || !x || !v)
        goto done;
    if (!sha1_pair((const unsigned char *)ident, strlen(ident), NULL, 0, h1))
        goto done;
    if (!sha1_pair(salt, SALT_LEN, h1, sizeof h1, xd))
        goto done;
    if (!BN_hex2bn(&N, N_HEX) || !BN_set_word(g, 7))
        goto done;
    if (!BN_lebin2bn(xd, sizeof xd, x))
        goto done;
    if (!BN_mod_exp(v, g, x, N, bctx))
        goto done;
    if (BN_bn2lebinpad(v, verifier, VERIFIER_LEN) != VERIFIER_LEN)
        goto done;
    ok = 1;

done:
    BN_free(N);
    BN_free(g);
    BN_free(x);
    BN_free(v);
    BN_CTX_free(bctx);
    memset(ident, 0, sizeof ident);
    return ok;
}

int main(int argc, char **argv)
{
    char user[MAX_USER + 1], pass[MAX_PASS + 2];
    unsigned char salt[SALT_LEN], verifier[VERIFIER_LEN];

    if (argc != 2 && argc != 3)
        return die_usage();
    if (!valid_user(argv[1])) {
        fprintf(stderr, "tc-account: username must be 1-16 letters or digits (A-Z, a-z, 0-9).\n");
        return 2;
    }
    /* stdin, not argv: argv is visible to every user on the host through ps. */
    if (!fgets(pass, sizeof pass, stdin))
        pass[0] = '\0';
    pass[strcspn(pass, "\n")] = '\0';
    if (!valid_pass(pass)) {
        memset(pass, 0, sizeof pass);
        fprintf(stderr, "tc-account: password must be 1-16 printable ASCII characters.\n");
        return 2;
    }
    if (argc == 3) {
        if (!parse_salt(argv[2], salt)) {
            fprintf(stderr, "tc-account: salt must be 64 hex characters.\n");
            return 2;
        }
    } else if (RAND_bytes(salt, SALT_LEN) != 1) {
        fprintf(stderr, "tc-account: could not read random bytes for the salt.\n");
        return 1;
    }

    strcpy(user, argv[1]);
    upper_ascii(user);
    upper_ascii(pass);

    if (!compute(user, pass, salt, verifier)) {
        fprintf(stderr, "tc-account: SRP6 computation failed (OpenSSL error).\n");
        return 1;
    }
    memset(pass, 0, sizeof pass);

    for (size_t i = 0; i < SALT_LEN; i++)
        printf("%02X", salt[i]);
    printf(" ");
    for (size_t i = 0; i < VERIFIER_LEN; i++)
        printf("%02X", verifier[i]);
    printf("\n");
    return 0;
}

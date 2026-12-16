#lang racket/base

;;; auth/libcrypto.rkt — the libcrypto entry points auth/jose.rkt uses, bound through Racket's own
;;; `openssl/libcrypto` (no package). Apart from jose.rkt because the FFI's `->` is not the
;;; contract library's. Each binding is #f where the library or the symbol is missing.

(require ffi/unsafe openssl/libcrypto)
(provide d2i-pubkey d2i-private pkey-free ctx-new ctx-free digests verify-init verify sign-init sign
         libcrypto)

(define-cpointer-type _EVP_PKEY)
(define-cpointer-type _EVP_MD_CTX)
(define-cpointer-type _EVP_MD)
(define-syntax-rule (crypto name type) (get-ffi-obj name libcrypto type (lambda () #f)))

(define d2i-pubkey (crypto "d2i_PUBKEY" (_fun _pointer (_ptr io _pointer) _long -> _EVP_PKEY/null)))
(define d2i-private (crypto "d2i_AutoPrivateKey" (_fun _pointer (_ptr io _pointer) _long -> _EVP_PKEY/null)))
(define pkey-free (crypto "EVP_PKEY_free" (_fun _EVP_PKEY -> _void)))
(define ctx-new (crypto "EVP_MD_CTX_new" (_fun -> _EVP_MD_CTX/null)))
(define ctx-free (crypto "EVP_MD_CTX_free" (_fun _EVP_MD_CTX -> _void)))
(define digests
  (hash 'sha256 (crypto "EVP_sha256" (_fun -> _EVP_MD))
        'sha384 (crypto "EVP_sha384" (_fun -> _EVP_MD))
        'sha512 (crypto "EVP_sha512" (_fun -> _EVP_MD))))
(define verify-init (crypto "EVP_DigestVerifyInit" (_fun _EVP_MD_CTX _pointer _EVP_MD _pointer _EVP_PKEY -> _int)))
(define verify (crypto "EVP_DigestVerify" (_fun _EVP_MD_CTX _bytes _size _bytes _size -> _int)))
(define sign-init (crypto "EVP_DigestSignInit" (_fun _EVP_MD_CTX _pointer _EVP_MD _pointer _EVP_PKEY -> _int)))
(define sign (crypto "EVP_DigestSign" (_fun _EVP_MD_CTX _pointer (len : (_ptr io _size)) _bytes _size -> (r : _int) -> (values r len))))


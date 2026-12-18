#lang racket/base

;;; tests/server-spec-driven-test.rkt — the repository's first rule, held for the server's modules that
;;; implement what guides state (the root CLAUDE.md, "The rule: everything is spec driven"; the
;;; foundation's kernel/spec-driven.rkt and its own tests/spec-driven-test.rkt; this file has a
;;; name of its own because the two packages share the `fhir` collection): they name the
;;; guides' urls and codes through the generated modules and type none as text. Each exception is
;;; named with its reason.

(module+ test
  (require rackunit racket/list
           fhir/kernel/spec-driven fhir/kernel/code-set
           (prefix-in backport: fhir/subscriptions/backport/codes)
           (prefix-in r4: fhir/core/r4/codes)
           (prefix-in r5: fhir/core/r5/codes))

  (define (held file allowed #:sets [sets backport:code-sets])
    (test-case file
      (check-equal? (literal-problems (collection-file-path file "fhir") #:code-sets sets #:allowed allowed)
                    '())))
  (define message "a word of a message")
  (define wire "an HTTP method of the wire (the HTTP layer's, not a Bundle entry's)")

  ;; a store that notifies
  (held "store/subscriptions.rkt" `(("POST" . ,wire)))
  ;; a guide read as the specification of a server, and held against what the server executes
  (held "store/ig-plan.rkt" '())
  (held "store/ig-capability.rkt" '())
  ;; Bulk Data's `$export` (fhir/bulkdata/guide: its definitions and codes, generated)
  (held "http/bulk-export.rkt" `(("GET" . ,wire) ("POST" . ,wire) ("DELETE" . ,wire)
                                 ("0" . "a _count of nothing: a _typeFilter's search asked only what it leaves out"))
        #:sets r4:code-sets)
  ;; CDS Hooks over HTTP
  (held "http/cds-hooks.rkt" `(("GET" . ,wire) ("POST" . ,wire)) #:sets r4:code-sets)
  ;; FHIR's own codes (fhir/core/: generated from the core packages): the capability app's runtime
  ;; (R6, whose sets these are as R5's), and the store's Bundles (every release)
  (held "capability/runtime.rkt"
        `(("deleted" . ,message) ("instance" . ,message) ("type" . ,message) ("none" . ,message)
          ("0" . "a _count of nothing, a search parameter's value")
          ("value" . "the prefix of a value[x] key"))
        #:sets r5:code-sets)
  (held "store/bundle.rkt"
        (let ([link "a datatype's name: the types whose values a transaction rewrites (http.html#trules)"])
          `(("url" . ,link) ("uuid" . ,link) ("uri" . ,link)
            ("xhtml" . "a datatype's name: the narrative, whose links a transaction rewrites (http.html#trules)")))
        #:sets r4:code-sets)
  ;; what a guide says that the generated server does not enforce
  (held "store/scaffold.rkt" `(("none" . ,message)
                                ("Basic" . "a resource type's name (the Basic resource), not R4's Basic security service"))
        #:sets r4:code-sets)
  ;; a server compiled from the whole guide: the code its English was compiled to, checked and run
  (held "store/build.rkt"
        `(("target" . "the name of a CQL rule's parameter: the record being written")
          ("previous" . "the name of a CQL rule's parameter: the version held")
          ("example" . "the folder the guide's examples are copied to, as a package keeps them")
          ("GET" . "a request test's method when it names none: an HTTP method of the wire"))
        #:sets r4:code-sets)
  (held "store/rule-kit.rkt" '() #:sets r4:code-sets)
  ;; SMART (fhir/auth): its names are the generated tables' (fhir/smart/spec, checked by auth/names.rkt)
  (held "auth/authority.rkt"
        `(("none" . "RFC 7591 2's token_endpoint_auth_method of a public client, not a map group mode"))
        #:sets r4:code-sets)
  (held "auth/launch.rkt"
        `(("none" . "RFC 7591 2's token_endpoint_auth_method of a public client, not a map group mode")
          ("capabilities" . "a .well-known/smart-configuration field, checked by config-field against SMART's generated list")
          ("error" . "RFC 6749 4.1.2.1's redirect parameter naming an authorization error, not an issue severity"))
        #:sets r4:code-sets)
  (held "auth/compartment.rkt" '() #:sets r4:code-sets)
  (held "auth/enforce.rkt" '() #:sets r4:code-sets)
  (held "auth/scopes.rkt" '() #:sets r4:code-sets))

#lang racket/base

;;; store-contents.rkt — what a store holds, as a value two stores can be compared by: every table
;;; a write fills, its rows sorted, without the instant a resource was written at and the hash
;;; that follows it. For the tests that hold one way of writing to another (bulk-test, shard-test).

(require racket/list json db fhir/store/fhir-sqlite)
(provide contents without-instant)

;; without-instant : json-text -> jsexpr   a stored resource without meta.lastUpdated
(define (without-instant text)
  (define js (string->jsexpr text))
  (hash-set js 'meta (hash-remove (hash-ref js 'meta) 'lastUpdated)))

;; contents : store -> hash   table -> its rows, sorted (the resource tables without instants and
;; hashes, which follow the instant)
(define (contents store)
  (call-with-store-connection store
    (lambda (c)
      (define (rows sql) (sort (map vector->list (query-rows c sql)) string<? #:key (lambda (r) (format "~s" r))))
      (hash 'resources (for/list ([r (in-list (rows "SELECT resource_type, id, version_id, json(resource) FROM fhir_resources"))])
                         (list (car r) (cadr r) (caddr r) (without-instant (cadddr r))))
            'history (for/list ([r (in-list (rows "SELECT resource_type, id, version_id, json(resource) FROM fhir_history"))])
                       (list (car r) (cadr r) (caddr r) (without-instant (cadddr r))))
            'tokens (rows "SELECT resource_type, resource_id, param_name, system, code FROM fhir_token_index")
            'texts (rows "SELECT resource_type, param_name, system, code, text, text_norm FROM fhir_token_text")
            'references (rows "SELECT resource_type, resource_id, param_name, target_type, target_id FROM fhir_reference_index")
            'strings (rows "SELECT resource_type, resource_id, param_name, value_norm, value_exact FROM fhir_string_index")
            'dates (rows "SELECT resource_type, resource_id, param_name, low, high, local_low, local_high FROM fhir_date_index")
            'numbers (rows "SELECT resource_type, resource_id, param_name, value FROM fhir_number_index")
            'quantities (rows "SELECT resource_type, resource_id, param_name, value, system, code FROM fhir_quantity_index")
            'indexes (rows "SELECT name FROM sqlite_master WHERE type='index' AND sql IS NOT NULL")))))

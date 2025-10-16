;; FertFi Fertilizer Token Contract
;; SIP-010 Compliant Fungible Token for Agricultural Fertilizer Marketplace
;; Implements minting, burning, transfers with access controls

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-INSUFFICIENT-BALANCE (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-UNAUTHORIZED (err u103))
(define-constant ERR-TOKEN-NOT-FOUND (err u104))
(define-constant ERR-INVALID-PRINCIPAL (err u105))
(define-constant ERR-TRANSFER-FAILED (err u106))
(define-constant ERR-MINT-FAILED (err u107))
(define-constant ERR-BURN-FAILED (err u108))
(define-constant ERR-INVALID-METADATA (err u109))
(define-constant ERR-SUPPLIER-NOT-AUTHORIZED (err u110))

;; Token Configuration
(define-constant TOKEN-NAME "Fertilizer Token")
(define-constant TOKEN-SYMBOL "FERT")
(define-constant TOKEN-DECIMALS u6)
(define-constant TOKEN-URI u"https://api.fertfi.dev/token-metadata")

;; Token Supply Management
(define-data-var total-supply uint u0)
(define-data-var max-supply uint u1000000000000) ;; 1 million tokens with 6 decimals

;; Access Control
(define-map authorized-suppliers principal bool)
(define-map authorized-minters principal bool)
(define-map authorized-burners principal bool)

;; Token Metadata
(define-map token-metadata
    { token-id: uint }
    {
        fertilizer-type: (string-ascii 50),
        quality-grade: (string-ascii 1),
        production-date: uint,
        expiration-date: uint,
        manufacturer: principal,
        batch-number: (string-ascii 32),
        npk-ratio: (string-ascii 16),
        organic-certified: bool,
        created-at: uint
    }
)

;; Balance tracking
(define-map balances principal uint)

;; Token ID counter
(define-data-var next-token-id uint u1)

;; Block counter
(define-data-var current-block uint u0)

;; Supplier tracking
(define-map supplier-info
    principal
    {
        total-minted: uint,
        total-burned: uint,
        reputation-score: uint,
        is-verified: bool,
        registration-date: uint
    }
)

;; Transaction history for audit trail
(define-map transaction-history
    uint
    {
        from: (optional principal),
        to: (optional principal),
        amount: uint,
        transaction-type: (string-ascii 20),
        timestamp: uint,
        metadata: (optional (buff 34))
    }
)

(define-data-var next-tx-id uint u1)

;; SIP-010 Implementation

;; Get token name
(define-read-only (get-name)
    (ok TOKEN-NAME)
)

;; Get token symbol
(define-read-only (get-symbol)
    (ok TOKEN-SYMBOL)
)

;; Get token decimals
(define-read-only (get-decimals)
    (ok TOKEN-DECIMALS)
)

;; Get balance of a principal
(define-read-only (get-balance (who principal))
    (ok (default-to u0 (map-get? balances who)))
)

;; Get total supply
(define-read-only (get-total-supply)
    (ok (var-get total-supply))
)

;; Get token URI
(define-read-only (get-token-uri)
    (ok (some TOKEN-URI))
)

;; Transfer function
(define-public (transfer (amount uint) (from principal) (to principal) (memo (optional (buff 34))))
    (begin
        ;; Validate parameters
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq from to)) ERR-INVALID-PRINCIPAL)
        
        ;; Check authorization
        (asserts! (or (is-eq tx-sender from) (is-eq tx-sender CONTRACT-OWNER)) ERR-UNAUTHORIZED)
        
        ;; Get current balances
        (let (
            (from-balance (default-to u0 (map-get? balances from)))
            (to-balance (default-to u0 (map-get? balances to)))
        )
            ;; Check sufficient balance
            (asserts! (>= from-balance amount) ERR-INSUFFICIENT-BALANCE)
            
            ;; Update balances
            (map-set balances from (- from-balance amount))
            (map-set balances to (+ to-balance amount))
            
            ;; Record transaction
            (record-transaction (some from) (some to) amount "transfer" memo)
            
            ;; Emit transfer event
            (print {
                type: "ft-transfer",
                from: from,
                to: to,
                amount: amount,
                memo: memo
            })
            
            (ok true)
        )
    )
)

;; Administrative Functions

;; Add authorized supplier
(define-public (add-authorized-supplier (supplier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (map-set authorized-suppliers supplier true)
        (map-set supplier-info supplier {
            total-minted: u0,
            total-burned: u0,
            reputation-score: u100,
            is-verified: true,
            registration-date: (var-get current-block)
        })
        (ok true)
    )
)

;; Remove authorized supplier
(define-public (remove-authorized-supplier (supplier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (map-delete authorized-suppliers supplier)
        (ok true)
    )
)

;; Add authorized minter
(define-public (add-authorized-minter (minter principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (map-set authorized-minters minter true)
        (ok true)
    )
)

;; Mint new tokens with metadata
(define-public (mint (amount uint) (recipient principal) (fertilizer-type (string-ascii 50)) (quality-grade (string-ascii 1)) (npk-ratio (string-ascii 16)) (organic-certified bool) (batch-number (string-ascii 32)) (expiration-date uint))
    (begin
        ;; Validate authorization
        (asserts! (or 
            (is-eq tx-sender CONTRACT-OWNER)
            (default-to false (map-get? authorized-suppliers tx-sender))
            (default-to false (map-get? authorized-minters tx-sender))
        ) ERR-SUPPLIER-NOT-AUTHORIZED)
        
        ;; Validate parameters
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> (len fertilizer-type) u0) ERR-INVALID-METADATA)
        (asserts! (> expiration-date (var-get current-block)) ERR-INVALID-METADATA)
        
        ;; Check max supply
        (asserts! (<= (+ (var-get total-supply) amount) (var-get max-supply)) ERR-MINT-FAILED)
        
        ;; Get current balance and token ID
        (let (
            (current-balance (default-to u0 (map-get? balances recipient)))
            (token-id (var-get next-token-id))
        )
            ;; Update balance and supply
            (map-set balances recipient (+ current-balance amount))
            (var-set total-supply (+ (var-get total-supply) amount))
            (var-set next-token-id (+ token-id u1))
            
            ;; Store token metadata
            (map-set token-metadata
                { token-id: token-id }
                {
                    fertilizer-type: fertilizer-type,
                    quality-grade: quality-grade,
                    production-date: (var-get current-block),
                    expiration-date: expiration-date,
                    manufacturer: tx-sender,
                    batch-number: batch-number,
                    npk-ratio: npk-ratio,
                    organic-certified: organic-certified,
                    created-at: (var-get current-block)
                }
            )
            
            ;; Update supplier info
            (match (map-get? supplier-info tx-sender)
                supplier-data
                (map-set supplier-info tx-sender
                    (merge supplier-data { total-minted: (+ (get total-minted supplier-data) amount) })
                )
                true
            )
            
            ;; Record transaction
            (record-transaction none (some recipient) amount "mint" none)
            
            ;; Emit mint event
            (print {
                type: "ft-mint",
                recipient: recipient,
                amount: amount,
                token-id: token-id,
                fertilizer-type: fertilizer-type,
                batch-number: batch-number
            })
            
            (ok true)
        )
    )
)

;; Burn tokens (when fertilizer is consumed)
(define-public (burn (amount uint) (from principal))
    (begin
        ;; Validate authorization
        (asserts! (or 
            (is-eq tx-sender from)
            (is-eq tx-sender CONTRACT-OWNER)
            (default-to false (map-get? authorized-burners tx-sender))
        ) ERR-UNAUTHORIZED)
        
        ;; Validate parameters
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        
        ;; Get current balance
        (let (
            (current-balance (default-to u0 (map-get? balances from)))
        )
            ;; Check sufficient balance
            (asserts! (>= current-balance amount) ERR-INSUFFICIENT-BALANCE)
            
            ;; Update balance and supply
            (map-set balances from (- current-balance amount))
            (var-set total-supply (- (var-get total-supply) amount))
            
            ;; Update supplier burn count
            (match (map-get? supplier-info from)
                supplier-data
                (map-set supplier-info from
                    (merge supplier-data { total-burned: (+ (get total-burned supplier-data) amount) })
                )
                true
            )
            
            ;; Record transaction
            (record-transaction (some from) none amount "burn" none)
            
            ;; Emit burn event
            (print {
                type: "ft-burn",
                from: from,
                amount: amount,
                remaining-supply: (var-get total-supply)
            })
            
            (ok true)
        )
    )
)

;; Helper Functions

;; Record transaction for audit trail
(define-private (record-transaction (from (optional principal)) (to (optional principal)) (amount uint) (tx-type (string-ascii 20)) (memo (optional (buff 34))))
    (let (
        (tx-id (var-get next-tx-id))
    )
        (map-set transaction-history tx-id {
            from: from,
            to: to,
            amount: amount,
            transaction-type: tx-type,
            timestamp: (var-get current-block),
            metadata: memo
        })
        (var-set next-tx-id (+ tx-id u1))
    )
)

;; Read-only functions for querying

;; Check if supplier is authorized
(define-read-only (is-authorized-supplier (supplier principal))
    (default-to false (map-get? authorized-suppliers supplier))
)

;; Get supplier information
(define-read-only (get-supplier-info (supplier principal))
    (map-get? supplier-info supplier)
)

;; Get token metadata
(define-read-only (get-token-metadata (token-id uint))
    (map-get? token-metadata { token-id: token-id })
)

;; Get transaction history
(define-read-only (get-transaction (tx-id uint))
    (map-get? transaction-history tx-id)
)

;; Get max supply
(define-read-only (get-max-supply)
    (ok (var-get max-supply))
)

;; Get next token ID
(define-read-only (get-next-token-id)
    (var-get next-token-id)
)

;; Check if address has minimum balance for operations
(define-read-only (has-minimum-balance (who principal) (min-amount uint))
    (>= (default-to u0 (map-get? balances who)) min-amount)
)

;; Get contract owner
(define-read-only (get-contract-owner)
    CONTRACT-OWNER
)

;; Initialize contract with initial supply to owner
(begin
    (map-set authorized-suppliers CONTRACT-OWNER true)
    (map-set authorized-minters CONTRACT-OWNER true)
    (map-set authorized-burners CONTRACT-OWNER true)
)

;; title: fertilizer-token
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;


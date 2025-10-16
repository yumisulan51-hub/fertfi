;; FertFi Marketplace Contract
;; Decentralized marketplace for fertilizer tokens with fair access mechanisms
;; Implements order management, escrow, reputation system, and access controls

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u200))
(define-constant ERR-UNAUTHORIZED (err u201))
(define-constant ERR-INVALID-AMOUNT (err u202))
(define-constant ERR-INVALID-LISTING (err u203))
(define-constant ERR-LISTING-NOT-FOUND (err u204))
(define-constant ERR-LISTING-INACTIVE (err u205))
(define-constant ERR-INSUFFICIENT-BALANCE (err u206))
(define-constant ERR-INVALID-BUYER (err u207))
(define-constant ERR-ORDER-NOT-FOUND (err u208))
(define-constant ERR-ORDER-ALREADY-FULFILLED (err u209))
(define-constant ERR-ESCROW-FAILED (err u210))
(define-constant ERR-TRANSFER-FAILED (err u211))
(define-constant ERR-PURCHASE-LIMIT-EXCEEDED (err u212))
(define-constant ERR-COOLDOWN-ACTIVE (err u213))
(define-constant ERR-REPUTATION-TOO-LOW (err u214))
(define-constant ERR-INVALID-RATING (err u215))
(define-constant ERR-ALREADY-RATED (err u216))
(define-constant ERR-INVALID-PRICE (err u217))
(define-constant ERR-EXPIRED-LISTING (err u218))
(define-constant ERR-SELF-PURCHASE (err u219))
(define-constant ERR-INSUFFICIENT-ESCROW (err u220))

;; Platform Configuration
(define-constant PLATFORM-FEE-RATE u50)  ;; 0.5% (50 basis points)
(define-constant INSURANCE-FEE-RATE u25) ;; 0.25% (25 basis points)
(define-constant MIN-REPUTATION-SCORE u50) ;; Minimum reputation for high-value transactions
(define-constant LARGE-ORDER-THRESHOLD u10000000000) ;; 10,000 tokens (with 6 decimals)
(define-constant COOLDOWN-PERIOD u144) ;; ~24 hours in blocks (10 min per block)
(define-constant MAX-LISTING-DURATION u1008) ;; ~7 days in blocks

;; Fair Access Limits (monthly, in tokens with 6 decimals)
(define-constant SMALL-FARMER-LIMIT u1000000000) ;; 1,000 tokens
(define-constant MEDIUM-FARMER-LIMIT u5000000000) ;; 5,000 tokens
(define-constant BLOCKS-PER-MONTH u4320) ;; Approximate blocks in 30 days

;; Data Variables
(define-data-var next-listing-id uint u1)
(define-data-var next-order-id uint u1)
(define-data-var platform-fee-recipient principal CONTRACT-OWNER)
(define-data-var emergency-mode bool false)
(define-data-var total-volume uint u0)
(define-data-var total-transactions uint u0)
(define-data-var current-block uint u0)

;; Farmer Classification
(define-map farmer-classification
    principal
    {
        farm-size: uint, ;; in hectares
        classification: (string-ascii 10), ;; "small", "medium", "large"
        verified-date: uint,
        is-verified: bool
    }
)

;; Purchase Tracking for Fair Access
(define-map monthly-purchases
    { buyer: principal, month-block: uint }
    { total-purchased: uint }
)

;; Cooldown Tracking
(define-map purchase-cooldowns
    principal
    { last-large-purchase: uint }
)

;; Marketplace Listings
(define-map listings
    uint
    {
        seller: principal,
        fertilizer-type: (string-ascii 50),
        quantity: uint,
        price-per-unit: uint,
        quality-grade: (string-ascii 1),
        expiration-date: uint,
        location: (string-ascii 100),
        batch-number: (string-ascii 32),
        npk-ratio: (string-ascii 16),
        organic-certified: bool,
        min-order-size: uint,
        max-order-size: uint,
        created-at: uint,
        expires-at: uint,
        is-active: bool,
        remaining-quantity: uint
    }
)

;; Order Management
(define-map orders
    uint
    {
        buyer: principal,
        listing-id: uint,
        quantity: uint,
        total-price: uint,
        platform-fee: uint,
        insurance-fee: uint,
        escrow-amount: uint,
        order-status: (string-ascii 20),
        created-at: uint,
        deadline: uint,
        delivery-address: (string-ascii 200),
        special-instructions: (optional (string-ascii 500))
    }
)

;; Escrow Management
(define-map escrow-balances
    { order-id: uint }
    {
        buyer: principal,
        seller: principal,
        amount: uint,
        is-released: bool,
        release-date: (optional uint)
    }
)

;; Reputation System
(define-map user-reputation
    principal
    {
        total-transactions: uint,
        successful-transactions: uint,
        average-rating: uint,
        total-rating-points: uint,
        number-of-ratings: uint,
        reputation-score: uint
    }
)

;; Transaction Ratings
(define-map transaction-ratings
    { order-id: uint, rater: principal }
    {
        rating: uint,
        comment: (optional (string-ascii 200)),
        created-at: uint
    }
)

;; Priority Queue for Emergency Orders
(define-map emergency-orders
    uint
    {
        buyer: principal,
        fertilizer-type: (string-ascii 50),
        quantity: uint,
        urgency-level: uint,
        reason: (string-ascii 200),
        created-at: uint,
        is-fulfilled: bool
    }
)

(define-data-var next-emergency-id uint u1)

;; Public Functions

;; Register farmer with classification
(define-public (register-farmer (farm-size uint) (verification-docs (string-ascii 100)))
    (let (
        (classification (if (<= farm-size u50)
            "small"
            (if (<= farm-size u200)
                "medium"
                "large"
            )
        ))
    )
        (map-set farmer-classification tx-sender {
            farm-size: farm-size,
            classification: classification,
            verified-date: (var-get current-block),
            is-verified: false ;; Requires manual verification
        })
        
        ;; Initialize reputation
        (map-set user-reputation tx-sender {
            total-transactions: u0,
            successful-transactions: u0,
            average-rating: u0,
            total-rating-points: u0,
            number-of-ratings: u0,
            reputation-score: u100 ;; Starting score
        })
        
        (print {
            type: "farmer-registered",
            farmer: tx-sender,
            classification: classification,
            farm-size: farm-size
        })
        
        (ok true)
    )
)

;; Create marketplace listing
(define-public (create-listing (fertilizer-type (string-ascii 50)) (quantity uint) (price-per-unit uint) (quality-grade (string-ascii 1)) (expiration-date uint) (location (string-ascii 100)) (batch-number (string-ascii 32)) (npk-ratio (string-ascii 16)) (organic-certified bool) (min-order-size uint) (max-order-size uint) (listing-duration uint))
    (begin
        ;; Validate parameters
        (asserts! (> quantity u0) ERR-INVALID-AMOUNT)
        (asserts! (> price-per-unit u0) ERR-INVALID-PRICE)
        (asserts! (> expiration-date (var-get current-block)) ERR-INVALID-LISTING)
        (asserts! (<= listing-duration MAX-LISTING-DURATION) ERR-INVALID-LISTING)
        (asserts! (<= min-order-size max-order-size) ERR-INVALID-LISTING)
        
        ;; Check if seller has good reputation for large listings
        (if (>= quantity LARGE-ORDER-THRESHOLD)
            (asserts! (>= (get-reputation-score tx-sender) MIN-REPUTATION-SCORE) ERR-REPUTATION-TOO-LOW)
            true
        )
        
        (let (
            (listing-id (var-get next-listing-id))
            (expires-at (+ (var-get current-block) listing-duration))
        )
            ;; Create listing
            (map-set listings listing-id {
                seller: tx-sender,
                fertilizer-type: fertilizer-type,
                quantity: quantity,
                price-per-unit: price-per-unit,
                quality-grade: quality-grade,
                expiration-date: expiration-date,
                location: location,
                batch-number: batch-number,
                npk-ratio: npk-ratio,
                organic-certified: organic-certified,
                min-order-size: min-order-size,
                max-order-size: max-order-size,
                created-at: (var-get current-block),
                expires-at: expires-at,
                is-active: true,
                remaining-quantity: quantity
            })
            
            (var-set next-listing-id (+ listing-id u1))
            
            (print {
                type: "listing-created",
                listing-id: listing-id,
                seller: tx-sender,
                fertilizer-type: fertilizer-type,
                quantity: quantity,
                price-per-unit: price-per-unit
            })
            
            (ok listing-id)
        )
    )
)

;; Place order with fair access controls
(define-public (place-order (listing-id uint) (quantity uint) (delivery-address (string-ascii 200)) (special-instructions (optional (string-ascii 500))))
    (let (
        (listing (unwrap! (map-get? listings listing-id) ERR-LISTING-NOT-FOUND))
        (buyer-classification (map-get? farmer-classification tx-sender))
        (current-month-block (/ (var-get current-block) BLOCKS-PER-MONTH))
        (total-price (* quantity (get price-per-unit listing)))
        (platform-fee (/ (* total-price PLATFORM-FEE-RATE) u10000))
        (insurance-fee (/ (* total-price INSURANCE-FEE-RATE) u10000))
        (escrow-amount (+ total-price platform-fee insurance-fee))
    )
        ;; Validate listing
        (asserts! (get is-active listing) ERR-LISTING-INACTIVE)
        (asserts! (< (var-get current-block) (get expires-at listing)) ERR-EXPIRED-LISTING)
        (asserts! (<= quantity (get remaining-quantity listing)) ERR-INVALID-AMOUNT)
        (asserts! (>= quantity (get min-order-size listing)) ERR-INVALID-AMOUNT)
        (asserts! (<= quantity (get max-order-size listing)) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq tx-sender (get seller listing))) ERR-SELF-PURCHASE)
        
        ;; Check fair access limits for verified farmers
        (match buyer-classification
            farmer-data
            (begin
                (if (get is-verified farmer-data)
                    (asserts! (enforce-purchase-limits tx-sender (get classification farmer-data) quantity current-month-block) ERR-PURCHASE-LIMIT-EXCEEDED)
                    true
                )
                
                ;; Check cooldown for large purchases
                (if (>= quantity LARGE-ORDER-THRESHOLD)
                    (asserts! (enforce-cooldown-period tx-sender) ERR-COOLDOWN-ACTIVE)
                    true
                )
            )
            true ;; Non-registered users have no special limits
        )
        
        ;; Check buyer reputation for high-value orders
        (if (>= total-price LARGE-ORDER-THRESHOLD)
            (asserts! (>= (get-reputation-score tx-sender) MIN-REPUTATION-SCORE) ERR-REPUTATION-TOO-LOW)
            true
        )
        
        (let (
            (order-id (var-get next-order-id))
            (deadline (+ (var-get current-block) u1008)) ;; 7 days to fulfill
        )
            ;; Create order
            (map-set orders order-id {
                buyer: tx-sender,
                listing-id: listing-id,
                quantity: quantity,
                total-price: total-price,
                platform-fee: platform-fee,
                insurance-fee: insurance-fee,
                escrow-amount: escrow-amount,
                order-status: "pending",
                created-at: (var-get current-block),
                deadline: deadline,
                delivery-address: delivery-address,
                special-instructions: special-instructions
            })
            
            ;; Set up escrow
            (map-set escrow-balances { order-id: order-id } {
                buyer: tx-sender,
                seller: (get seller listing),
                amount: escrow-amount,
                is-released: false,
                release-date: none
            })
            
            ;; Update listing remaining quantity
            (map-set listings listing-id
                (merge listing { remaining-quantity: (- (get remaining-quantity listing) quantity) })
            )
            
            ;; Deactivate listing if fully sold
            (if (is-eq (- (get remaining-quantity listing) quantity) u0)
                (map-set listings listing-id
                    (merge listing { is-active: false })
                )
                true
            )
            
            ;; Update purchase tracking
            (update-monthly-purchase tx-sender current-month-block quantity)
            
            ;; Update cooldown if large purchase
            (if (>= quantity LARGE-ORDER-THRESHOLD)
                (map-set purchase-cooldowns tx-sender { last-large-purchase: (var-get current-block) })
                true
            )
            
            (var-set next-order-id (+ order-id u1))
            
            (print {
                type: "order-placed",
                order-id: order-id,
                buyer: tx-sender,
                listing-id: listing-id,
                quantity: quantity,
                total-price: total-price
            })
            
            (ok order-id)
        )
    )
)

;; Fulfill order (seller confirms delivery)
(define-public (fulfill-order (order-id uint) (delivery-proof (string-ascii 200)))
    (let (
        (order (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
        (escrow (unwrap! (map-get? escrow-balances { order-id: order-id }) ERR-ORDER-NOT-FOUND))
    )
        ;; Validate authorization
        (asserts! (is-eq tx-sender (get seller escrow)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get order-status order) "pending") ERR-ORDER-ALREADY-FULFILLED)
        (asserts! (< (var-get current-block) (get deadline order)) ERR-ORDER-NOT-FOUND)
        
        ;; Update order status
        (map-set orders order-id
            (merge order { order-status: "fulfilled" })
        )
        
        ;; Release escrow to seller
        (map-set escrow-balances { order-id: order-id }
            (merge escrow { 
                is-released: true,
                release-date: (some (var-get current-block))
            })
        )
        
        ;; Update reputation
        (update-user-reputation (get buyer order))
        (update-user-reputation tx-sender)
        
        ;; Update platform statistics
        (var-set total-volume (+ (var-get total-volume) (get total-price order)))
        (var-set total-transactions (+ (var-get total-transactions) u1))
        
        (print {
            type: "order-fulfilled",
            order-id: order-id,
            seller: tx-sender,
            buyer: (get buyer order),
            delivery-proof: delivery-proof
        })
        
        (ok true)
    )
)

;; Cancel order (before fulfillment)
(define-public (cancel-order (order-id uint) (reason (string-ascii 200)))
    (let (
        (order (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
        (escrow (unwrap! (map-get? escrow-balances { order-id: order-id }) ERR-ORDER-NOT-FOUND))
    )
        ;; Validate authorization (buyer or seller can cancel)
        (asserts! (or 
            (is-eq tx-sender (get buyer order))
            (is-eq tx-sender (get seller escrow))
        ) ERR-UNAUTHORIZED)
        
        (asserts! (is-eq (get order-status order) "pending") ERR-ORDER-ALREADY-FULFILLED)
        
        ;; Update order status
        (map-set orders order-id
            (merge order { order-status: "cancelled" })
        )
        
        ;; Return quantity to listing
        (match (map-get? listings (get listing-id order))
            listing
            (map-set listings (get listing-id order)
                (merge listing { 
                    remaining-quantity: (+ (get remaining-quantity listing) (get quantity order)),
                    is-active: true
                })
            )
            true
        )
        
        (print {
            type: "order-cancelled",
            order-id: order-id,
            cancelled-by: tx-sender,
            reason: reason
        })
        
        (ok true)
    )
)

;; Rate transaction (reputation system)
(define-public (rate-transaction (order-id uint) (rating uint) (comment (optional (string-ascii 200))))
    (let (
        (order (unwrap! (map-get? orders order-id) ERR-ORDER-NOT-FOUND))
        (escrow (unwrap! (map-get? escrow-balances { order-id: order-id }) ERR-ORDER-NOT-FOUND))
    )
        ;; Validate parameters
        (asserts! (and (>= rating u1) (<= rating u5)) ERR-INVALID-RATING)
        (asserts! (is-eq (get order-status order) "fulfilled") ERR-ORDER-NOT-FOUND)
        
        ;; Check if user is part of transaction
        (asserts! (or 
            (is-eq tx-sender (get buyer order))
            (is-eq tx-sender (get seller escrow))
        ) ERR-UNAUTHORIZED)
        
        ;; Check if already rated
        (asserts! (is-none (map-get? transaction-ratings { order-id: order-id, rater: tx-sender })) ERR-ALREADY-RATED)
        
        ;; Store rating
        (map-set transaction-ratings { order-id: order-id, rater: tx-sender } {
            rating: rating,
            comment: comment,
            created-at: (var-get current-block)
        })
        
        ;; Update reputation of the other party
        (let (
            (rated-user (if (is-eq tx-sender (get buyer order))
                (get seller escrow)
                (get buyer order)
            ))
        )
            (update-user-rating rated-user rating)
        )
        
        (print {
            type: "transaction-rated",
            order-id: order-id,
            rater: tx-sender,
            rating: rating
        })
        
        (ok true)
    )
)

;; Emergency order placement (priority access)
(define-public (place-emergency-order (fertilizer-type (string-ascii 50)) (quantity uint) (urgency-level uint) (reason (string-ascii 200)))
    (begin
        ;; Validate parameters
        (asserts! (> quantity u0) ERR-INVALID-AMOUNT)
        (asserts! (and (>= urgency-level u1) (<= urgency-level u5)) ERR-INVALID-AMOUNT)
        
        ;; Check if farmer is registered and verified
        (asserts! (match (map-get? farmer-classification tx-sender)
            farmer-data
            (get is-verified farmer-data)
            false
        ) ERR-UNAUTHORIZED)
        
        (let (
            (emergency-id (var-get next-emergency-id))
        )
            (map-set emergency-orders emergency-id {
                buyer: tx-sender,
                fertilizer-type: fertilizer-type,
                quantity: quantity,
                urgency-level: urgency-level,
                reason: reason,
                created-at: (var-get current-block),
                is-fulfilled: false
            })
            
            (var-set next-emergency-id (+ emergency-id u1))
            
            (print {
                type: "emergency-order-placed",
                emergency-id: emergency-id,
                buyer: tx-sender,
                urgency-level: urgency-level
            })
            
            (ok emergency-id)
        )
    )
)

;; Private Helper Functions

;; Enforce purchase limits based on farmer classification
(define-private (enforce-purchase-limits (buyer principal) (classification (string-ascii 10)) (quantity uint) (month-block uint))
    (let (
        (monthly-data (default-to { total-purchased: u0 } (map-get? monthly-purchases { buyer: buyer, month-block: month-block })))
        (new-total (+ (get total-purchased monthly-data) quantity))
        (limit (if (is-eq classification "small")
            SMALL-FARMER-LIMIT
            (if (is-eq classification "medium")
                MEDIUM-FARMER-LIMIT
                u0 ;; No limit for large farmers
            )
        ))
    )
        (if (> limit u0)
            (<= new-total limit)
            true
        )
    )
)

;; Enforce cooldown period for large purchases
(define-private (enforce-cooldown-period (buyer principal))
    (match (map-get? purchase-cooldowns buyer)
        cooldown-data
        (> (- (var-get current-block) (get last-large-purchase cooldown-data)) COOLDOWN-PERIOD)
        true
    )
)

;; Update monthly purchase tracking
(define-private (update-monthly-purchase (buyer principal) (month-block uint) (quantity uint))
    (let (
        (monthly-data (default-to { total-purchased: u0 } (map-get? monthly-purchases { buyer: buyer, month-block: month-block })))
    )
        (map-set monthly-purchases { buyer: buyer, month-block: month-block }
            { total-purchased: (+ (get total-purchased monthly-data) quantity) }
        )
    )
)

;; Update user reputation after transaction
(define-private (update-user-reputation (user principal))
    (let (
        (reputation (default-to {
            total-transactions: u0,
            successful-transactions: u0,
            average-rating: u0,
            total-rating-points: u0,
            number-of-ratings: u0,
            reputation-score: u100
        } (map-get? user-reputation user)))
    )
        (map-set user-reputation user
            (merge reputation {
                total-transactions: (+ (get total-transactions reputation) u1),
                successful-transactions: (+ (get successful-transactions reputation) u1)
            })
        )
    )
)

;; Update user rating
(define-private (update-user-rating (user principal) (rating uint))
    (let (
        (reputation (default-to {
            total-transactions: u0,
            successful-transactions: u0,
            average-rating: u0,
            total-rating-points: u0,
            number-of-ratings: u0,
            reputation-score: u100
        } (map-get? user-reputation user)))
        (new-total-points (+ (get total-rating-points reputation) rating))
        (new-rating-count (+ (get number-of-ratings reputation) u1))
        (new-average (/ new-total-points new-rating-count))
        (new-reputation-score (if (< u500 (+ u50 (* new-average u90))) u500 (+ u50 (* new-average u90))))
    )
        (map-set user-reputation user
            (merge reputation {
                total-rating-points: new-total-points,
                number-of-ratings: new-rating-count,
                average-rating: new-average,
                reputation-score: new-reputation-score
            })
        )
    )
)

;; Read-only Functions

;; Get listing details
(define-read-only (get-listing (listing-id uint))
    (map-get? listings listing-id)
)

;; Get order details
(define-read-only (get-order (order-id uint))
    (map-get? orders order-id)
)

;; Get user reputation score
(define-read-only (get-reputation-score (user principal))
    (get reputation-score (default-to {
        total-transactions: u0,
        successful-transactions: u0,
        average-rating: u0,
        total-rating-points: u0,
        number-of-ratings: u0,
        reputation-score: u100
    } (map-get? user-reputation user)))
)

;; Get farmer classification
(define-read-only (get-farmer-classification (farmer principal))
    (map-get? farmer-classification farmer)
)

;; Get monthly purchases
(define-read-only (get-monthly-purchases (buyer principal) (month-block uint))
    (map-get? monthly-purchases { buyer: buyer, month-block: month-block })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-volume: (var-get total-volume),
        total-transactions: (var-get total-transactions),
        platform-fee-rate: PLATFORM-FEE-RATE,
        insurance-fee-rate: INSURANCE-FEE-RATE
    }
)

;; Administrative Functions

;; Verify farmer (owner only)
(define-public (verify-farmer (farmer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (asserts! (is-some (map-get? farmer-classification farmer)) ERR-INVALID-LISTING)
        (match (map-get? farmer-classification farmer)
            farmer-data
            (begin
                (map-set farmer-classification farmer
                    (merge farmer-data { is-verified: true })
                )
                (ok true)
            )
            ERR-INVALID-LISTING
        )
    )
)

;; Emergency mode toggle (owner only)
(define-public (toggle-emergency-mode)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (var-set emergency-mode (not (var-get emergency-mode)))
        (ok (var-get emergency-mode))
    )
)

;; Update platform fee recipient (owner only)
(define-public (update-platform-fee-recipient (new-recipient principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
        (var-set platform-fee-recipient new-recipient)
        (ok true)
    )
)

;; title: marketplace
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


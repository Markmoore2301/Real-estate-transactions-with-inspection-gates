;; Real Estate Transaction Smart Contract with Inspection Gates
;; This contract manages property sales with multiple inspection checkpoints

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROPERTY-NOT-FOUND (err u101))
(define-constant ERR-INVALID-STATE (err u102))
(define-constant ERR-INSUFFICIENT-FUNDS (err u103))
(define-constant ERR-DEADLINE-PASSED (err u104))
(define-constant ERR-DEADLINE-NOT-REACHED (err u105))
(define-constant ERR-ALREADY-EXISTS (err u106))
(define-constant ERR-INSPECTION-FAILED (err u107))

;; Property States
(define-constant STATE-LISTED u1)
(define-constant STATE-OFFER-ACCEPTED u2)
(define-constant STATE-INSPECTION-PENDING u3)
(define-constant STATE-INSPECTION-PASSED u4)
(define-constant STATE-FINAL-INSPECTION-PENDING u5)
(define-constant STATE-FINAL-INSPECTION-PASSED u6)
(define-constant STATE-CLOSED u7)
(define-constant STATE-CANCELLED u8)

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Current time tracker (in blocks or units)
(define-data-var current-time uint u0)

;; Property counter
(define-data-var property-counter uint u0)

;; Property data structure
(define-map properties
    { property-id: uint }
    {
        seller: principal,
        buyer: (optional principal),
        inspector: (optional principal),
        price: uint,
        earnest-deposit: uint,
        state: uint,
        address: (string-ascii 200),
        offer-deadline: uint,
        inspection-deadline: uint,
        final-inspection-deadline: uint,
        closing-deadline: uint,
        inspection-passed: bool,
        final-inspection-passed: bool
    }
)
;; Escrow balances
(define-map escrow-balances
    { property-id: uint }
    { amount: uint }
)

;; Inspector registry
(define-map inspectors
    { inspector: principal }
    { certified: bool }
)

;; ============================================
;; Time Management Functions
;; ============================================

(define-public (advance-time (units uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (var-set current-time (+ (var-get current-time) units))
        (ok (var-get current-time))
    )
)

(define-read-only (get-current-time)
    (ok (var-get current-time))
)

;; ============================================
;; Admin Functions
;; ============================================

(define-public (register-inspector (inspector principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (ok (map-set inspectors { inspector: inspector } { certified: true }))
    )
)

(define-public (revoke-inspector (inspector principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (ok (map-set inspectors { inspector: inspector } { certified: false }))
    )
)

(define-read-only (is-certified-inspector (inspector principal))
    (default-to false (get certified (map-get? inspectors { inspector: inspector })))
)

;; ============================================
;; Property Listing Functions
;; ============================================

(define-public (list-property 
    (price uint)
    (earnest-amount uint)
    (address (string-ascii 200))
    (offer-period uint)
    (inspection-period uint)
    (final-inspection-period uint)
    (closing-period uint))
    (let
        (
            (property-id (+ (var-get property-counter) u1))
            (current (var-get current-time))
        )
        (asserts! (> price u0) ERR-INVALID-STATE)
        (asserts! (> earnest-amount u0) ERR-INVALID-STATE)
        
        (map-set properties
            { property-id: property-id }
            {
                seller: tx-sender,
                buyer: none,
                inspector: none,
                price: price,
                earnest-deposit: earnest-amount,
                state: STATE-LISTED,
                address: address,
                offer-deadline: (+ current offer-period),
                inspection-deadline: (+ current (+ offer-period inspection-period)),
                final-inspection-deadline: (+ current (+ offer-period (+ inspection-period final-inspection-period))),
                closing-deadline: (+ current (+ offer-period (+ inspection-period (+ final-inspection-period closing-period)))),
                inspection-passed: false,
                final-inspection-passed: false
            }
        )
        
        (var-set property-counter property-id)
        (ok property-id)
    )
)

;; ============================================
;; Buyer Functions
;; ============================================

(define-public (make-offer (property-id uint) (inspector principal))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (earnest (get earnest-deposit property))
            (current (var-get current-time))
        )
        (asserts! (is-eq (get state property) STATE-LISTED) ERR-INVALID-STATE)
        (asserts! (<= current (get offer-deadline property)) ERR-DEADLINE-PASSED)
        (asserts! (is-certified-inspector inspector) ERR-NOT-AUTHORIZED)
        (asserts! (not (is-eq tx-sender (get seller property))) ERR-NOT-AUTHORIZED)
        
        ;; Transfer earnest deposit to escrow
        (try! (stx-transfer? earnest tx-sender (as-contract tx-sender)))
        
        ;; Update property state
        (map-set properties
            { property-id: property-id }
            (merge property {
                buyer: (some tx-sender),
                inspector: (some inspector),
                state: STATE-OFFER-ACCEPTED
            })
        )
        
        ;; Record escrow balance
        (map-set escrow-balances
            { property-id: property-id }
            { amount: earnest }
        )
        
        (ok true)
    )
)

(define-public (deposit-funds (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (escrow (unwrap! (map-get? escrow-balances { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (buyer (unwrap! (get buyer property) ERR-NOT-AUTHORIZED))
            (remaining (- (get price property) (get amount escrow)))
        )
        (asserts! (is-eq tx-sender buyer) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get state property) STATE-FINAL-INSPECTION-PASSED) ERR-INVALID-STATE)
        
        ;; Transfer remaining funds to escrow
        (try! (stx-transfer? remaining tx-sender (as-contract tx-sender)))
        
        ;; Update escrow balance
        (map-set escrow-balances
            { property-id: property-id }
            { amount: (+ (get amount escrow) remaining) }
        )
        
        (ok true)
    )
)

;; ============================================
;; Inspector Functions
;; ============================================

(define-public (start-inspection (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (inspector (unwrap! (get inspector property) ERR-NOT-AUTHORIZED))
        )
        (asserts! (is-eq tx-sender inspector) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get state property) STATE-OFFER-ACCEPTED) ERR-INVALID-STATE)
        
        (map-set properties
            { property-id: property-id }
            (merge property { state: STATE-INSPECTION-PENDING })
        )
        
        (ok true)
    )
)

(define-public (complete-inspection (property-id uint) (passed bool))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (inspector (unwrap! (get inspector property) ERR-NOT-AUTHORIZED))
            (current (var-get current-time))
        )
        (asserts! (is-eq tx-sender inspector) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get state property) STATE-INSPECTION-PENDING) ERR-INVALID-STATE)
        (asserts! (<= current (get inspection-deadline property)) ERR-DEADLINE-PASSED)
        
        (if passed
            ;; Inspection passed - move to next gate
            (begin
                (map-set properties
                    { property-id: property-id }
                    (merge property {
                        state: STATE-INSPECTION-PASSED,
                        inspection-passed: true
                    })
                )
                (ok true)
            )
            ;; Inspection failed - cancel and return earnest
            (begin
                (try! (return-earnest-to-buyer property-id))
                (map-set properties
                    { property-id: property-id }
                    (merge property { state: STATE-CANCELLED })
                )
                (ok true)
            )
        )
    )
)

(define-public (start-final-inspection (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (inspector (unwrap! (get inspector property) ERR-NOT-AUTHORIZED))
        )
        (asserts! (is-eq tx-sender inspector) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get state property) STATE-INSPECTION-PASSED) ERR-INVALID-STATE)
        
        (map-set properties
            { property-id: property-id }
            (merge property { state: STATE-FINAL-INSPECTION-PENDING })
        )
        
        (ok true)
    )
)

(define-public (complete-final-inspection (property-id uint) (passed bool))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (inspector (unwrap! (get inspector property) ERR-NOT-AUTHORIZED))
            (current (var-get current-time))
        )
        (asserts! (is-eq tx-sender inspector) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get state property) STATE-FINAL-INSPECTION-PENDING) ERR-INVALID-STATE)
        (asserts! (<= current (get final-inspection-deadline property)) ERR-DEADLINE-PASSED)
        
        (if passed
            ;; Final inspection passed - ready for closing
            (begin
                (map-set properties
                    { property-id: property-id }
                    (merge property {
                        state: STATE-FINAL-INSPECTION-PASSED,
                        final-inspection-passed: true
                    })
                )
                (ok true)
            )
            ;; Final inspection failed - cancel and return earnest
            (begin
                (try! (return-earnest-to-buyer property-id))
                (map-set properties
                    { property-id: property-id }
                    (merge property { state: STATE-CANCELLED })
                )
                (ok true)
            )
        )
    )
)

;; ============================================
;; Closing Functions
;; ============================================

(define-public (close-sale (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (escrow (unwrap! (map-get? escrow-balances { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (seller (get seller property))
            (current (var-get current-time))
        )
        (asserts! (is-eq tx-sender seller) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get state property) STATE-FINAL-INSPECTION-PASSED) ERR-INVALID-STATE)
        (asserts! (<= current (get closing-deadline property)) ERR-DEADLINE-PASSED)
        (asserts! (is-eq (get amount escrow) (get price property)) ERR-INSUFFICIENT-FUNDS)
        
        ;; Transfer funds from escrow to seller
        (try! (as-contract (stx-transfer? (get amount escrow) tx-sender seller)))
        
        ;; Update property state
        (map-set properties
            { property-id: property-id }
            (merge property { state: STATE-CLOSED })
        )
        
        ;; Clear escrow
        (map-delete escrow-balances { property-id: property-id })
        
        (ok true)
    )
)

;; ============================================
;; Cancellation Functions
;; ============================================

(define-public (cancel-by-buyer (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (buyer (unwrap! (get buyer property) ERR-NOT-AUTHORIZED))
        )
        (asserts! (is-eq tx-sender buyer) ERR-NOT-AUTHORIZED)
        (asserts! (or 
            (is-eq (get state property) STATE-OFFER-ACCEPTED)
            (is-eq (get state property) STATE-INSPECTION-PENDING)
        ) ERR-INVALID-STATE)
        
        ;; Forfeit earnest deposit to seller
        (try! (transfer-earnest-to-seller property-id))
        
        (map-set properties
            { property-id: property-id }
            (merge property { state: STATE-CANCELLED })
        )
        
        (ok true)
    )
)

(define-public (cancel-by-seller (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (current (var-get current-time))
        )
        (asserts! (is-eq tx-sender (get seller property)) ERR-NOT-AUTHORIZED)
        (asserts! (or
            (is-eq (get state property) STATE-LISTED)
            (and 
                (is-eq (get state property) STATE-OFFER-ACCEPTED)
                (> current (get offer-deadline property))
            )
        ) ERR-INVALID-STATE)
        
        ;; Return earnest deposit if exists
        (if (is-some (get buyer property))
            (try! (return-earnest-to-buyer property-id))
            true
        )
        
        (map-set properties
            { property-id: property-id }
            (merge property { state: STATE-CANCELLED })
        )
        
        (ok true)
    )
)

;; ============================================
;; Helper Functions
;; ============================================

(define-private (return-earnest-to-buyer (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (escrow (unwrap! (map-get? escrow-balances { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (buyer (unwrap! (get buyer property) ERR-NOT-AUTHORIZED))
        )
        (try! (as-contract (stx-transfer? (get amount escrow) tx-sender buyer)))
        (map-delete escrow-balances { property-id: property-id })
        (ok true)
    )
)

(define-private (transfer-earnest-to-seller (property-id uint))
    (let
        (
            (property (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (escrow (unwrap! (map-get? escrow-balances { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
            (seller (get seller property))
        )
        (try! (as-contract (stx-transfer? (get amount escrow) tx-sender seller)))
        (map-delete escrow-balances { property-id: property-id })
        (ok true)
    )
)

;; ============================================
;; Read-Only Functions
;; ============================================

(define-read-only (get-property (property-id uint))
    (map-get? properties { property-id: property-id })
)

(define-read-only (get-escrow-balance (property-id uint))
    (map-get? escrow-balances { property-id: property-id })
)

(define-read-only (get-property-state (property-id uint))
    (ok (get state (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND)))
)

(define-read-only (get-property-count)
    (ok (var-get property-counter))
)
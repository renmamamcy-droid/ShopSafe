;; ShopSafe Escrow Manager Contract
;; Handles secure buyer-seller transactions with automated escrow services

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u1001))
(define-constant ERR-TRANSACTION-NOT-FOUND (err u1002))
(define-constant ERR-INVALID-STATUS (err u1003))
(define-constant ERR-INSUFFICIENT-FUNDS (err u1004))
(define-constant ERR-INVALID-PARTICIPANT (err u1005))
(define-constant ERR-DISPUTE-EXISTS (err u1006))
(define-constant ERR-DISPUTE-NOT-FOUND (err u1007))
(define-constant ERR-INVALID-AMOUNT (err u1008))
(define-constant ERR-TIMEOUT-NOT-REACHED (err u1009))
(define-constant ERR-ALREADY-RATED (err u1010))

;; Transaction Status Constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-ACCEPTED u1)
(define-constant STATUS-SHIPPED u2)
(define-constant STATUS-DELIVERED u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-DISPUTED u5)
(define-constant STATUS-CANCELLED u6)
(define-constant STATUS-REFUNDED u7)

;; Dispute Status Constants
(define-constant DISPUTE-OPEN u0)
(define-constant DISPUTE-RESOLVED u1)
(define-constant DISPUTE-CANCELLED u2)

;; Fee percentage (1% = 100 basis points)
(define-constant ESCROW-FEE-BPS u100)
(define-constant BASIS-POINTS u10000)

;; Timeout constants (in blocks)
(define-constant DEFAULT-ACCEPTANCE-TIMEOUT u1440) ;; ~24 hours
(define-constant DEFAULT-DELIVERY-TIMEOUT u4320)  ;; ~72 hours
(define-constant DEFAULT-CONFIRMATION-TIMEOUT u2160) ;; ~36 hours
(define-constant DEFAULT-DISPUTE-TIMEOUT u7200)   ;; ~120 hours

;; Data Variables
(define-data-var next-transaction-id uint u1)
(define-data-var next-dispute-id uint u1)
(define-data-var contract-balance uint u0)
(define-data-var total-fees-collected uint u0)

;; Data Maps

;; Transaction data structure
(define-map transactions uint {
    buyer: principal,
    seller: principal,
    amount: uint,
    fee: uint,
    status: uint,
    created-at: uint,
    accepted-at: (optional uint),
    shipped-at: (optional uint),
    delivered-at: (optional uint),
    completed-at: (optional uint),
    acceptance-timeout: uint,
    delivery-timeout: uint,
    confirmation-timeout: uint,
    item-description: (string-ascii 256),
    shipping-info: (optional (string-ascii 512))
})

;; Dispute data structure
(define-map disputes uint {
    transaction-id: uint,
    complainant: principal,
    respondent: principal,
    reason: (string-ascii 512),
    evidence: (string-ascii 1024),
    status: uint,
    created-at: uint,
    resolved-at: (optional uint),
    resolution: (optional (string-ascii 512)),
    awarded-to: (optional principal)
})

;; User transaction count for reputation purposes
(define-map user-transaction-count principal uint)

;; User dispute count
(define-map user-dispute-count principal uint)

;; Track user ratings given (to prevent duplicate ratings)
(define-map user-ratings {transaction-id: uint, rater: principal} bool)

;; Helper Functions

;; Calculate escrow fee
(define-private (calculate-fee (amount uint))
    (/ (* amount ESCROW-FEE-BPS) BASIS-POINTS)
)

;; Get current block height
(define-private (get-current-block)
    stacks-block-height
)

;; Check if user is participant in transaction
(define-private (is-participant (transaction-id uint) (user principal))
    (match (map-get? transactions transaction-id)
        transaction (or (is-eq user (get buyer transaction)) 
                       (is-eq user (get seller transaction)))
        false
    )
)

;; Check if timeout has been reached
(define-private (is-timeout-reached (created-at uint) (timeout-blocks uint))
    (>= (get-current-block) (+ created-at timeout-blocks))
)

;; Update user transaction count
(define-private (increment-user-transaction-count (user principal))
    (let ((current-count (default-to u0 (map-get? user-transaction-count user))))
        (map-set user-transaction-count user (+ current-count u1))
    )
)

;; Update user dispute count
(define-private (increment-user-dispute-count (user principal))
    (let ((current-count (default-to u0 (map-get? user-dispute-count user))))
        (map-set user-dispute-count user (+ current-count u1))
    )
)

;; Public Functions

;; Create new escrow transaction
(define-public (create-transaction 
    (seller principal) 
    (amount uint) 
    (item-description (string-ascii 256))
    (acceptance-timeout-blocks (optional uint))
    (delivery-timeout-blocks (optional uint))
    (confirmation-timeout-blocks (optional uint))
)
    (let (
        (transaction-id (var-get next-transaction-id))
        (fee (calculate-fee amount))
        (total-amount (+ amount fee))
        (acceptance-timeout (default-to DEFAULT-ACCEPTANCE-TIMEOUT acceptance-timeout-blocks))
        (delivery-timeout (default-to DEFAULT-DELIVERY-TIMEOUT delivery-timeout-blocks))
        (confirmation-timeout (default-to DEFAULT-CONFIRMATION-TIMEOUT confirmation-timeout-blocks))
    )
        ;; Validate inputs
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq tx-sender seller)) ERR-INVALID-PARTICIPANT)
        
        ;; Transfer funds to contract
        (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
        
        ;; Create transaction record
        (map-set transactions transaction-id {
            buyer: tx-sender,
            seller: seller,
            amount: amount,
            fee: fee,
            status: STATUS-PENDING,
            created-at: (get-current-block),
            accepted-at: none,
            shipped-at: none,
            delivered-at: none,
            completed-at: none,
            acceptance-timeout: acceptance-timeout,
            delivery-timeout: delivery-timeout,
            confirmation-timeout: confirmation-timeout,
            item-description: item-description,
            shipping-info: none
        })
        
        ;; Update contract state
        (var-set next-transaction-id (+ transaction-id u1))
        (var-set contract-balance (+ (var-get contract-balance) total-amount))
        (increment-user-transaction-count tx-sender)
        
        (ok transaction-id)
    )
)

;; Seller accepts transaction
(define-public (accept-transaction (transaction-id uint))
    (let ((transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND)))
        ;; Validate seller and status
        (asserts! (is-eq tx-sender (get seller transaction)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status transaction) STATUS-PENDING) ERR-INVALID-STATUS)
        (asserts! (not (is-timeout-reached (get created-at transaction) (get acceptance-timeout transaction))) ERR-TIMEOUT-NOT-REACHED)
        
        ;; Update transaction
        (map-set transactions transaction-id 
            (merge transaction {
                status: STATUS-ACCEPTED,
                accepted-at: (some (get-current-block))
            })
        )
        
        (increment-user-transaction-count tx-sender)
        (ok true)
    )
)

;; Seller marks item as shipped
(define-public (mark-shipped (transaction-id uint) (shipping-info (string-ascii 512)))
    (let ((transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND)))
        ;; Validate seller and status
        (asserts! (is-eq tx-sender (get seller transaction)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status transaction) STATUS-ACCEPTED) ERR-INVALID-STATUS)
        
        ;; Update transaction
        (map-set transactions transaction-id 
            (merge transaction {
                status: STATUS-SHIPPED,
                shipped-at: (some (get-current-block)),
                shipping-info: (some shipping-info)
            })
        )
        
        (ok true)
    )
)

;; Buyer confirms delivery
(define-public (confirm-delivery (transaction-id uint))
    (let ((transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND)))
        ;; Validate buyer and status
        (asserts! (is-eq tx-sender (get buyer transaction)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status transaction) STATUS-SHIPPED) ERR-INVALID-STATUS)
        
        ;; Update transaction and release funds
        (map-set transactions transaction-id 
            (merge transaction {
                status: STATUS-DELIVERED,
                delivered-at: (some (get-current-block))
            })
        )
        
        ;; Release funds to seller
        (try! (release-funds-to-seller transaction-id))
        
        (ok true)
    )
)

;; Internal function to release funds to seller
(define-private (release-funds-to-seller (transaction-id uint))
    (let ((transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND)))
        ;; Transfer amount to seller
        (try! (as-contract (stx-transfer? (get amount transaction) tx-sender (get seller transaction))))
        
        ;; Update contract state
        (var-set contract-balance (- (var-get contract-balance) (get amount transaction)))
        (var-set total-fees-collected (+ (var-get total-fees-collected) (get fee transaction)))
        
        ;; Mark transaction as completed
        (map-set transactions transaction-id 
            (merge transaction {
                status: STATUS-COMPLETED,
                completed-at: (some (get-current-block))
            })
        )
        
        (ok true)
    )
)

;; Auto-release funds after timeout
(define-public (auto-release-funds (transaction-id uint))
    (let ((transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND)))
        ;; Check if delivery timeout reached
        (asserts! (is-eq (get status transaction) STATUS-SHIPPED) ERR-INVALID-STATUS)
        (asserts! (is-timeout-reached (unwrap! (get shipped-at transaction) ERR-INVALID-STATUS) (get delivery-timeout transaction)) ERR-TIMEOUT-NOT-REACHED)
        
        ;; Release funds to seller
        (try! (release-funds-to-seller transaction-id))
        
        (ok true)
    )
)

;; File dispute
(define-public (file-dispute (transaction-id uint) (reason (string-ascii 512)) (evidence (string-ascii 1024)))
    (let (
        (transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND))
        (dispute-id (var-get next-dispute-id))
    )
        ;; Validate participant and status
        (asserts! (is-participant transaction-id tx-sender) ERR-UNAUTHORIZED)
        (asserts! (<= (get status transaction) STATUS-DELIVERED) ERR-INVALID-STATUS)
        
        ;; Create dispute record
        (map-set disputes dispute-id {
            transaction-id: transaction-id,
            complainant: tx-sender,
            respondent: (if (is-eq tx-sender (get buyer transaction)) 
                           (get seller transaction) 
                           (get buyer transaction)),
            reason: reason,
            evidence: evidence,
            status: DISPUTE-OPEN,
            created-at: (get-current-block),
            resolved-at: none,
            resolution: none,
            awarded-to: none
        })
        
        ;; Update transaction status
        (map-set transactions transaction-id 
            (merge transaction {status: STATUS-DISPUTED})
        )
        
        ;; Update state
        (var-set next-dispute-id (+ dispute-id u1))
        (increment-user-dispute-count tx-sender)
        
        (ok dispute-id)
    )
)

;; Resolve dispute (admin function)
(define-public (resolve-dispute 
    (dispute-id uint) 
    (awarded-to principal) 
    (resolution (string-ascii 512))
)
    (let ((dispute (unwrap! (map-get? disputes dispute-id) ERR-DISPUTE-NOT-FOUND)))
        ;; Only contract owner can resolve disputes
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status dispute) DISPUTE-OPEN) ERR-INVALID-STATUS)
        
        ;; Update dispute
        (map-set disputes dispute-id 
            (merge dispute {
                status: DISPUTE-RESOLVED,
                resolved-at: (some (get-current-block)),
                resolution: (some resolution),
                awarded-to: (some awarded-to)
            })
        )
        
        ;; Release funds based on resolution
        (try! (resolve-transaction-funds (get transaction-id dispute) awarded-to))
        
        (ok true)
    )
)

;; Internal function to resolve transaction funds
(define-private (resolve-transaction-funds (transaction-id uint) (awarded-to principal))
    (let ((transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND)))
        (if (is-eq awarded-to (get seller transaction))
            ;; Award to seller
            (try! (release-funds-to-seller transaction-id))
            ;; Award to buyer (refund)
            (begin
                (try! (as-contract (stx-transfer? (get amount transaction) tx-sender (get buyer transaction))))
                (var-set contract-balance (- (var-get contract-balance) (get amount transaction)))
                (var-set total-fees-collected (+ (var-get total-fees-collected) (get fee transaction)))
                (map-set transactions transaction-id 
                    (merge transaction {
                        status: STATUS-REFUNDED,
                        completed-at: (some (get-current-block))
                    })
                )
            )
        )
        (ok true)
    )
)

;; Cancel transaction (before acceptance)
(define-public (cancel-transaction (transaction-id uint))
    (let ((transaction (unwrap! (map-get? transactions transaction-id) ERR-TRANSACTION-NOT-FOUND)))
        ;; Only buyer can cancel, only if pending and timeout reached
        (asserts! (is-eq tx-sender (get buyer transaction)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status transaction) STATUS-PENDING) ERR-INVALID-STATUS)
        (asserts! (is-timeout-reached (get created-at transaction) (get acceptance-timeout transaction)) ERR-TIMEOUT-NOT-REACHED)
        
        ;; Refund buyer
        (try! (as-contract (stx-transfer? (+ (get amount transaction) (get fee transaction)) tx-sender (get buyer transaction))))
        
        ;; Update state
        (var-set contract-balance (- (var-get contract-balance) (+ (get amount transaction) (get fee transaction))))
        (map-set transactions transaction-id 
            (merge transaction {
                status: STATUS-CANCELLED,
                completed-at: (some (get-current-block))
            })
        )
        
        (ok true)
    )
)

;; Withdraw collected fees (admin only)
(define-public (withdraw-fees (recipient principal))
    (let ((fees (var-get total-fees-collected)))
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (asserts! (> fees u0) ERR-INSUFFICIENT-FUNDS)
        
        (try! (as-contract (stx-transfer? fees tx-sender recipient)))
        (var-set contract-balance (- (var-get contract-balance) fees))
        (var-set total-fees-collected u0)
        
        (ok fees)
    )
)

;; Read-only functions

;; Get transaction details
(define-read-only (get-transaction (transaction-id uint))
    (map-get? transactions transaction-id)
)

;; Get dispute details
(define-read-only (get-dispute (dispute-id uint))
    (map-get? disputes dispute-id)
)

;; Get user transaction count
(define-read-only (get-user-transaction-count (user principal))
    (default-to u0 (map-get? user-transaction-count user))
)

;; Get user dispute count
(define-read-only (get-user-dispute-count (user principal))
    (default-to u0 (map-get? user-dispute-count user))
)

;; Get contract balance
(define-read-only (get-contract-balance)
    (var-get contract-balance)
)

;; Get total fees collected
(define-read-only (get-total-fees-collected)
    (var-get total-fees-collected)
)

;; Get next transaction ID
(define-read-only (get-next-transaction-id)
    (var-get next-transaction-id)
)

;; Get next dispute ID
(define-read-only (get-next-dispute-id)
    (var-get next-dispute-id)
)

;; title: escrow-manager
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


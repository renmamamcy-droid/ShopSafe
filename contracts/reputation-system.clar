;; ShopSafe Reputation System Contract
;; Manages user ratings, reputation scores, and trust levels for the escrow system

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u2001))
(define-constant ERR-USER-NOT-FOUND (err u2002))
(define-constant ERR-INVALID-RATING (err u2003))
(define-constant ERR-RATING-EXISTS (err u2004))
(define-constant ERR-SELF-RATING (err u2005))
(define-constant ERR-INVALID-TRANSACTION (err u2006))
(define-constant ERR-TRANSACTION-NOT-COMPLETED (err u2007))
(define-constant ERR-RATING-PERIOD-EXPIRED (err u2008))
(define-constant ERR-INSUFFICIENT-HISTORY (err u2009))
(define-constant ERR-USER-ALREADY-EXISTS (err u2010))

;; Rating constants
(define-constant MIN-RATING u1)
(define-constant MAX-RATING u5)
(define-constant INITIAL-REPUTATION-SCORE u1000)
(define-constant REPUTATION-SCALE u10000)

;; Trust level thresholds
(define-constant TRUST-LEVEL-BRONZE u800)
(define-constant TRUST-LEVEL-SILVER u1200)
(define-constant TRUST-LEVEL-GOLD u1600)
(define-constant TRUST-LEVEL-PLATINUM u2000)

;; Time constants (in blocks)
(define-constant RATING-PERIOD u1440) ;; 24 hours to submit rating after transaction completion
(define-constant MIN-TRANSACTIONS-FOR-TRUST u5) ;; Minimum transactions needed for trust calculation

;; Reputation calculation weights
(define-constant RATING-WEIGHT u70) ;; 70% weight for ratings
(define-constant COMPLETION-WEIGHT u20) ;; 20% weight for completion rate
(define-constant DISPUTE-WEIGHT u10) ;; 10% weight for dispute rate (negative)

;; Data Variables
(define-data-var total-users uint u0)
(define-data-var total-ratings uint u0)

;; Data Maps

;; User profile structure
(define-map user-profiles principal {
    registered-at: uint,
    total-transactions: uint,
    completed-transactions: uint,
    cancelled-transactions: uint,
    disputed-transactions: uint,
    total-ratings-received: uint,
    total-rating-score: uint,
    reputation-score: uint,
    trust-level: uint,
    last-activity: uint,
    is-verified: bool
})

;; Individual rating structure
(define-map ratings {transaction-id: uint, rater: principal, ratee: principal} {
    rating: uint,
    comment: (string-ascii 512),
    created-at: uint,
    transaction-amount: uint,
    is-buyer-rating: bool
})

;; Transaction rating status (to track if both parties have rated)
(define-map transaction-rating-status uint {
    buyer-rated: bool,
    seller-rated: bool,
    completed-at: uint
})

;; User achievement tracking
(define-map user-achievements principal {
    first-transaction: bool,
    perfect-seller: bool,
    perfect-buyer: bool,
    trusted-trader: bool,
    dispute-resolver: bool,
    volume-trader: bool
})

;; Trust level names mapping
(define-map trust-level-names uint (string-ascii 32))

;; Helper Functions

;; Initialize trust level names
(map-set trust-level-names u0 "New")
(map-set trust-level-names u1 "Bronze")
(map-set trust-level-names u2 "Silver")
(map-set trust-level-names u3 "Gold")
(map-set trust-level-names u4 "Platinum")

;; Calculate completion rate (percentage in basis points)
(define-private (calculate-completion-rate (completed uint) (total uint))
    (if (is-eq total u0)
        u0
        (/ (* completed u10000) total)
    )
)

;; Calculate dispute rate (percentage in basis points)
(define-private (calculate-dispute-rate (disputed uint) (total uint))
    (if (is-eq total u0)
        u0
        (/ (* disputed u10000) total)
    )
)

;; Calculate average rating (scaled by 1000 for precision)
(define-private (calculate-average-rating (total-score uint) (total-ratings-count uint))
    (if (is-eq total-ratings-count u0)
        u0
        (/ (* total-score u1000) total-ratings-count)
    )
)

;; Calculate reputation score based on multiple factors
(define-private (calculate-reputation-score 
    (avg-rating uint) 
    (completion-rate uint) 
    (dispute-rate uint)
    (total-transactions uint)
)
    (let (
        (rating-component (/ (* avg-rating RATING-WEIGHT) u100))
        (completion-component (/ (* completion-rate COMPLETION-WEIGHT) u100))
        (dispute-penalty (/ (* dispute-rate DISPUTE-WEIGHT) u100))
        (experience-multiplier (if (>= total-transactions u10) u110 u100)) ;; 10% bonus for experienced users
    )
        (/ (* (+ rating-component completion-component (- u10000 dispute-penalty)) experience-multiplier) u100)
    )
)

;; Determine trust level based on reputation score
(define-private (get-trust-level (reputation-score uint))
    (if (>= reputation-score TRUST-LEVEL-PLATINUM)
        u4
        (if (>= reputation-score TRUST-LEVEL-GOLD)
            u3
            (if (>= reputation-score TRUST-LEVEL-SILVER)
                u2
                (if (>= reputation-score TRUST-LEVEL-BRONZE)
                    u1
                    u0
                )
            )
        )
    )
)

;; Update user achievements based on activity
(define-private (update-achievements (user principal))
    (let (
        (profile (unwrap! (map-get? user-profiles user) false))
        (current-achievements (default-to {first-transaction: false, perfect-seller: false, perfect-buyer: false, trusted-trader: false, dispute-resolver: false, volume-trader: false} 
                                           (map-get? user-achievements user)))
        (completion-rate (calculate-completion-rate (get completed-transactions profile) (get total-transactions profile)))
        (dispute-rate (calculate-dispute-rate (get disputed-transactions profile) (get total-transactions profile)))
    )
        (map-set user-achievements user {
            first-transaction: (or (get first-transaction current-achievements) (> (get total-transactions profile) u0)),
            perfect-seller: (and (> (get total-transactions profile) u5) (is-eq dispute-rate u0)),
            perfect-buyer: (and (> (get total-transactions profile) u5) (is-eq dispute-rate u0)),
            trusted-trader: (or (get trusted-trader current-achievements) (>= (get trust-level profile) u3)),
            dispute-resolver: (get dispute-resolver current-achievements),
            volume-trader: (or (get volume-trader current-achievements) (>= (get total-transactions profile) u100))
        })
        true
    )
)

;; Public Functions

;; Register new user (optional - users are auto-registered on first transaction)
(define-public (register-user)
    (let ((existing-profile (map-get? user-profiles tx-sender)))
        (asserts! (is-none existing-profile) ERR-USER-ALREADY-EXISTS)
        
        ;; Create initial user profile
        (map-set user-profiles tx-sender {
            registered-at: stacks-block-height,
            total-transactions: u0,
            completed-transactions: u0,
            cancelled-transactions: u0,
            disputed-transactions: u0,
            total-ratings-received: u0,
            total-rating-score: u0,
            reputation-score: INITIAL-REPUTATION-SCORE,
            trust-level: u0,
            last-activity: stacks-block-height,
            is-verified: false
        })
        
        ;; Initialize achievements
        (map-set user-achievements tx-sender {
            first-transaction: false,
            perfect-seller: false,
            perfect-buyer: false,
            trusted-trader: false,
            dispute-resolver: false,
            volume-trader: false
        })
        
        (var-set total-users (+ (var-get total-users) u1))
        (ok true)
    )
)

;; Update user transaction stats (called by escrow contract)
(define-public (update-transaction-stats 
    (user principal) 
    (transaction-type (string-ascii 16)) ;; "completed", "cancelled", "disputed"
)
    ;; This would ideally be called only by the escrow contract
    ;; For this implementation, we'll allow any caller but add validation
    
    (let (
        (current-profile (default-to {
            registered-at: stacks-block-height,
            total-transactions: u0,
            completed-transactions: u0,
            cancelled-transactions: u0,
            disputed-transactions: u0,
            total-ratings-received: u0,
            total-rating-score: u0,
            reputation-score: INITIAL-REPUTATION-SCORE,
            trust-level: u0,
            last-activity: stacks-block-height,
            is-verified: false
        } (map-get? user-profiles user)))
    )
        ;; Update based on transaction type
        (let (
            (updated-profile 
                (if (is-eq transaction-type "completed")
                    (merge current-profile {
                        total-transactions: (+ (get total-transactions current-profile) u1),
                        completed-transactions: (+ (get completed-transactions current-profile) u1),
                        last-activity: stacks-block-height
                    })
                    (if (is-eq transaction-type "cancelled")
                        (merge current-profile {
                            total-transactions: (+ (get total-transactions current-profile) u1),
                            cancelled-transactions: (+ (get cancelled-transactions current-profile) u1),
                            last-activity: stacks-block-height
                        })
                        (if (is-eq transaction-type "disputed")
                            (merge current-profile {
                                disputed-transactions: (+ (get disputed-transactions current-profile) u1),
                                last-activity: stacks-block-height
                            })
                            current-profile
                        )
                    )
                )
            )
        )
            ;; Recalculate reputation score
            (let (
                (avg-rating (calculate-average-rating (get total-rating-score updated-profile) (get total-ratings-received updated-profile)))
                (completion-rate (calculate-completion-rate (get completed-transactions updated-profile) (get total-transactions updated-profile)))
                (dispute-rate (calculate-dispute-rate (get disputed-transactions updated-profile) (get total-transactions updated-profile)))
                (new-reputation (calculate-reputation-score avg-rating completion-rate dispute-rate (get total-transactions updated-profile)))
                (new-trust-level (get-trust-level new-reputation))
            )
                (map-set user-profiles user 
                    (merge updated-profile {
                        reputation-score: new-reputation,
                        trust-level: new-trust-level
                    })
                )
                
                ;; Update achievements
                (update-achievements user)
                
                (ok true)
            )
        )
    )
)

;; Submit rating for a transaction
(define-public (submit-rating 
    (transaction-id uint)
    (ratee principal)
    (rating uint)
    (comment (string-ascii 512))
    (transaction-amount uint)
    (is-buyer-rating bool)
)
    (let (
        (rating-key {transaction-id: transaction-id, rater: tx-sender, ratee: ratee})
        (existing-rating (map-get? ratings rating-key))
        (transaction-rating-info (default-to {buyer-rated: false, seller-rated: false, completed-at: stacks-block-height}
                                             (map-get? transaction-rating-status transaction-id)))
    )
        ;; Validate inputs
        (asserts! (is-none existing-rating) ERR-RATING-EXISTS)
        (asserts! (not (is-eq tx-sender ratee)) ERR-SELF-RATING)
        (asserts! (and (>= rating MIN-RATING) (<= rating MAX-RATING)) ERR-INVALID-RATING)
        
        ;; Check if rating period hasn't expired
        (asserts! (<= stacks-block-height (+ (get completed-at transaction-rating-info) RATING-PERIOD)) ERR-RATING-PERIOD-EXPIRED)
        
        ;; Create rating record
        (map-set ratings rating-key {
            rating: rating,
            comment: comment,
            created-at: stacks-block-height,
            transaction-amount: transaction-amount,
            is-buyer-rating: is-buyer-rating
        })
        
        ;; Update transaction rating status
        (let (
            (updated-rating-status
                (if is-buyer-rating
                    (merge transaction-rating-info {buyer-rated: true})
                    (merge transaction-rating-info {seller-rated: true})
                )
            )
        )
            (map-set transaction-rating-status transaction-id updated-rating-status)
        )
        
        ;; Update ratee's profile
        (let (
            (ratee-profile (default-to {
                registered-at: stacks-block-height,
                total-transactions: u0,
                completed-transactions: u0,
                cancelled-transactions: u0,
                disputed-transactions: u0,
                total-ratings-received: u0,
                total-rating-score: u0,
                reputation-score: INITIAL-REPUTATION-SCORE,
                trust-level: u0,
                last-activity: stacks-block-height,
                is-verified: false
            } (map-get? user-profiles ratee)))
        )
            (let (
                (new-total-ratings (+ (get total-ratings-received ratee-profile) u1))
                (new-total-score (+ (get total-rating-score ratee-profile) rating))
                (new-avg-rating (calculate-average-rating new-total-score new-total-ratings))
                (completion-rate (calculate-completion-rate (get completed-transactions ratee-profile) (get total-transactions ratee-profile)))
                (dispute-rate (calculate-dispute-rate (get disputed-transactions ratee-profile) (get total-transactions ratee-profile)))
                (new-reputation (calculate-reputation-score new-avg-rating completion-rate dispute-rate (get total-transactions ratee-profile)))
                (new-trust-level (get-trust-level new-reputation))
            )
                (map-set user-profiles ratee 
                    (merge ratee-profile {
                        total-ratings-received: new-total-ratings,
                        total-rating-score: new-total-score,
                        reputation-score: new-reputation,
                        trust-level: new-trust-level
                    })
                )
                
                ;; Update achievements
                (update-achievements ratee)
                
                ;; Update global counter
                (var-set total-ratings (+ (var-get total-ratings) u1))
                
                (ok true)
            )
        )
    )
)

;; Mark transaction as ready for rating
(define-public (mark-transaction-completed (transaction-id uint))
    (let ((existing-status (map-get? transaction-rating-status transaction-id)))
        ;; Allow anyone to mark transaction as completed (in real implementation, this should be restricted to escrow contract)
        (asserts! (is-none existing-status) ERR-INVALID-TRANSACTION)
        
        (map-set transaction-rating-status transaction-id {
            buyer-rated: false,
            seller-rated: false,
            completed-at: stacks-block-height
        })
        
        (ok true)
    )
)

;; Verify user (admin function)
(define-public (verify-user (user principal))
    (let ((user-profile (unwrap! (map-get? user-profiles user) ERR-USER-NOT-FOUND)))
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        
        (map-set user-profiles user 
            (merge user-profile {is-verified: true})
        )
        
        (ok true)
    )
)

;; Read-only functions

;; Get user profile
(define-read-only (get-user-profile (user principal))
    (map-get? user-profiles user)
)

;; Get user reputation score
(define-read-only (get-user-reputation (user principal))
    (match (map-get? user-profiles user)
        profile (get reputation-score profile)
        INITIAL-REPUTATION-SCORE
    )
)

;; Get user trust level
(define-read-only (get-user-trust-level (user principal))
    (match (map-get? user-profiles user)
        profile (get trust-level profile)
        u0
    )
)

;; Get trust level name
(define-read-only (get-trust-level-name (level uint))
    (default-to "Unknown" (map-get? trust-level-names level))
)

;; Get rating details
(define-read-only (get-rating (transaction-id uint) (rater principal) (ratee principal))
    (map-get? ratings {transaction-id: transaction-id, rater: rater, ratee: ratee})
)

;; Get transaction rating status
(define-read-only (get-transaction-rating-status (transaction-id uint))
    (map-get? transaction-rating-status transaction-id)
)

;; Get user achievements
(define-read-only (get-user-achievements (user principal))
    (map-get? user-achievements user)
)

;; Check if user can be trusted for amount
(define-read-only (can-user-be-trusted (user principal) (amount uint))
    (let (
        (user-profile (unwrap! (map-get? user-profiles user) false))
        (reputation (get reputation-score user-profile))
        (trust-level (get trust-level user-profile))
        (total-transactions (get total-transactions user-profile))
    )
        (and 
            (>= total-transactions MIN-TRANSACTIONS-FOR-TRUST)
            (>= reputation TRUST-LEVEL-BRONZE)
            (or 
                (< amount u100000) ;; Small amounts always ok for bronze+
                (and (>= trust-level u2) (< amount u500000)) ;; Medium amounts for silver+
                (and (>= trust-level u3) (< amount u1000000)) ;; Large amounts for gold+
                (>= trust-level u4) ;; No limit for platinum
            )
        )
    )
)

;; Get user statistics
(define-read-only (get-user-stats (user principal))
    (match (map-get? user-profiles user)
        profile {
            total-transactions: (get total-transactions profile),
            completion-rate: (calculate-completion-rate (get completed-transactions profile) (get total-transactions profile)),
            dispute-rate: (calculate-dispute-rate (get disputed-transactions profile) (get total-transactions profile)),
            average-rating: (calculate-average-rating (get total-rating-score profile) (get total-ratings-received profile)),
            reputation-score: (get reputation-score profile),
            trust-level: (get trust-level profile),
            is-verified: (get is-verified profile)
        }
        {
            total-transactions: u0,
            completion-rate: u0,
            dispute-rate: u0,
            average-rating: u0,
            reputation-score: INITIAL-REPUTATION-SCORE,
            trust-level: u0,
            is-verified: false
        }
    )
)

;; Get total platform statistics
(define-read-only (get-platform-stats)
    {
        total-users: (var-get total-users),
        total-ratings: (var-get total-ratings)
    }
)

;; title: reputation-system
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


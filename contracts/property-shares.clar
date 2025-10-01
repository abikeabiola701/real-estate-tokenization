;; title: property-shares
;; version: 1.0.0
;; summary: A smart contract for tokenizing real estate properties into fractional shares
;; description: Enables micro-investments, rental income distribution, and governance voting for real estate properties

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-BALANCE (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-PROPERTY-NOT-ACTIVE (err u104))
(define-constant ERR-ALREADY-EXISTS (err u105))
(define-constant ERR-VOTING-CLOSED (err u106))
(define-constant ERR-ALREADY-VOTED (err u107))
(define-constant ERR-INSUFFICIENT-SHARES (err u108))
(define-constant ERR-TRANSFER-FAILED (err u109))
(define-constant ERR-UNAUTHORIZED (err u110))

;; data vars
(define-data-var next-property-id uint u1)
(define-data-var next-proposal-id uint u1)
(define-data-var platform-fee-rate uint u250) ;; 2.5% in basis points
(define-data-var minimum-investment uint u5000000) ;; 50 STX in microSTX

;; data maps
;; Property information storage
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-utf8 500),
    total-shares: uint,
    share-price: uint,
    total-raised: uint,
    rental-income-pool: uint,
    is-active: bool,
    created-at: uint,
    property-value: uint,
    annual-rental-yield: uint
  }
)

;; Individual share ownership tracking
(define-map share-balances
  { property-id: uint, owner: principal }
  { shares: uint, last-distribution-claim: uint }
)

;; Total shares owned by each investor across all properties
(define-map investor-totals
  { investor: principal }
  { total-properties: uint, total-investment: uint }
)

;; Rental income distribution tracking
(define-map income-distributions
  { property-id: uint, distribution-id: uint }
  {
    amount: uint,
    distribution-date: uint,
    total-shares-eligible: uint,
    claimed-amount: uint
  }
)

;; Governance proposals for property decisions
(define-map proposals
  { proposal-id: uint }
  {
    property-id: uint,
    proposer: principal,
    title: (string-ascii 100),
    description: (string-utf8 500),
    voting-ends: uint,
    votes-for: uint,
    votes-against: uint,
    total-voting-shares: uint,
    executed: bool,
    proposal-type: (string-ascii 50)
  }
)

;; Individual votes on proposals
(define-map votes
  { proposal-id: uint, voter: principal }
  { shares-voted: uint, vote-direction: bool }
)

;; Property maintenance and improvement records
(define-map maintenance-records
  { property-id: uint, record-id: uint }
  {
    description: (string-utf8 300),
    cost: uint,
    date: uint,
    approved-by-vote: uint
  }
)

;; public functions

;; Register a new property for tokenization
(define-public (register-property 
  (name (string-ascii 100))
  (description (string-utf8 500))
  (total-shares uint)
  (share-price uint)
  (property-value uint)
  (annual-rental-yield uint)
)
  (let
    (
      (property-id (var-get next-property-id))
    )
    (asserts! (> total-shares u0) ERR-INVALID-AMOUNT)
    (asserts! (> share-price u0) ERR-INVALID-AMOUNT)
    (asserts! (> property-value u0) ERR-INVALID-AMOUNT)
    
    ;; Store property information
    (map-set properties
      { property-id: property-id }
      {
        owner: tx-sender,
        name: name,
        description: description,
        total-shares: total-shares,
        share-price: share-price,
        total-raised: u0,
        rental-income-pool: u0,
        is-active: true,
        created-at: burn-block-height,
        property-value: property-value,
        annual-rental-yield: annual-rental-yield
      }
    )
    
    ;; Increment property ID counter
    (var-set next-property-id (+ property-id u1))
    
    (ok property-id)
  )
)

;; Purchase property shares
(define-public (purchase-shares (property-id uint) (shares-to-buy uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-NOT-FOUND))
      (total-cost (* shares-to-buy (get share-price property)))
      (current-shares (default-to u0 (get shares (map-get? share-balances { property-id: property-id, owner: tx-sender }))))
    )
    (asserts! (get is-active property) ERR-PROPERTY-NOT-ACTIVE)
    (asserts! (> shares-to-buy u0) ERR-INVALID-AMOUNT)
    (asserts! (>= total-cost (var-get minimum-investment)) ERR-INVALID-AMOUNT)
    (asserts! (<= (+ (get total-raised property) total-cost) 
                  (* (get total-shares property) (get share-price property))) ERR-INSUFFICIENT-SHARES)
    
    ;; Transfer STX from buyer to property owner
    (try! (stx-transfer? total-cost tx-sender (get owner property)))
    
    ;; Update share balance for buyer
    (map-set share-balances
      { property-id: property-id, owner: tx-sender }
      { shares: (+ current-shares shares-to-buy), last-distribution-claim: u0 }
    )
    
    ;; Update property total raised
    (map-set properties
      { property-id: property-id }
      (merge property { total-raised: (+ (get total-raised property) total-cost) })
    )
    
    ;; Update investor totals
    (let
      ((investor-data (default-to { total-properties: u0, total-investment: u0 } 
                                 (map-get? investor-totals { investor: tx-sender }))))
      (map-set investor-totals
        { investor: tx-sender }
        {
          total-properties: (if (is-eq current-shares u0) 
                               (+ (get total-properties investor-data) u1)
                               (get total-properties investor-data)),
          total-investment: (+ (get total-investment investor-data) total-cost)
        }
      )
    )
    
    (ok shares-to-buy)
  )
)

;; Transfer shares between investors
(define-public (transfer-shares (property-id uint) (shares-to-transfer uint) (recipient principal))
  (let
    (
      (sender-balance (unwrap! (map-get? share-balances { property-id: property-id, owner: tx-sender }) ERR-NOT-FOUND))
      (recipient-balance (default-to { shares: u0, last-distribution-claim: u0 } 
                                   (map-get? share-balances { property-id: property-id, owner: recipient })))
    )
    (asserts! (>= (get shares sender-balance) shares-to-transfer) ERR-INSUFFICIENT-SHARES)
    (asserts! (> shares-to-transfer u0) ERR-INVALID-AMOUNT)
    
    ;; Update sender balance
    (map-set share-balances
      { property-id: property-id, owner: tx-sender }
      (merge sender-balance { shares: (- (get shares sender-balance) shares-to-transfer) })
    )
    
    ;; Update recipient balance
    (map-set share-balances
      { property-id: property-id, owner: recipient }
      (merge recipient-balance { shares: (+ (get shares recipient-balance) shares-to-transfer) })
    )
    
    (ok true)
  )
)

;; Distribute rental income to shareholders
(define-public (distribute-rental-income (property-id uint) (amount uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get owner property)) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Update rental income pool
    (map-set properties
      { property-id: property-id }
      (merge property { rental-income-pool: (+ (get rental-income-pool property) amount) })
    )
    
    (ok amount)
  )
)

;; Claim proportional rental income
(define-public (claim-rental-income (property-id uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-NOT-FOUND))
      (balance (unwrap! (map-get? share-balances { property-id: property-id, owner: tx-sender }) ERR-NOT-FOUND))
      (claimable-amount (/ (* (get rental-income-pool property) (get shares balance)) 
                          (get total-shares property)))
    )
    (asserts! (> claimable-amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer claimable amount to investor
    (try! (as-contract (stx-transfer? claimable-amount tx-sender tx-sender)))
    
    ;; Update rental income pool
    (map-set properties
      { property-id: property-id }
      (merge property { rental-income-pool: (- (get rental-income-pool property) claimable-amount) })
    )
    
    (ok claimable-amount)
  )
)

;; Create governance proposal
(define-public (create-proposal
  (property-id uint)
  (title (string-ascii 100))
  (description (string-utf8 500))
  (voting-duration uint)
  (proposal-type (string-ascii 50))
)
  (let
    (
      (proposal-id (var-get next-proposal-id))
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-NOT-FOUND))
      (proposer-balance (unwrap! (map-get? share-balances { property-id: property-id, owner: tx-sender }) ERR-NOT-FOUND))
    )
    (asserts! (> (get shares proposer-balance) u0) ERR-INSUFFICIENT-SHARES)
    
    ;; Create proposal
    (map-set proposals
      { proposal-id: proposal-id }
      {
        property-id: property-id,
        proposer: tx-sender,
        title: title,
        description: description,
        voting-ends: (+ burn-block-height voting-duration),
        votes-for: u0,
        votes-against: u0,
        total-voting-shares: (get total-shares property),
        executed: false,
        proposal-type: proposal-type
      }
    )
    
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

;; Vote on governance proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-direction bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-NOT-FOUND))
      (voter-balance (unwrap! (map-get? share-balances { property-id: (get property-id proposal), owner: tx-sender }) ERR-NOT-FOUND))
      (voting-shares (get shares voter-balance))
    )
    (asserts! (> voting-shares u0) ERR-INSUFFICIENT-SHARES)
    (asserts! (< burn-block-height (get voting-ends proposal)) ERR-VOTING-CLOSED)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: tx-sender })) ERR-ALREADY-VOTED)
    
    ;; Record vote
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      { shares-voted: voting-shares, vote-direction: vote-direction }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        votes-for: (if vote-direction (+ (get votes-for proposal) voting-shares) (get votes-for proposal)),
        votes-against: (if vote-direction (get votes-against proposal) (+ (get votes-against proposal) voting-shares))
      })
    )
    
    (ok true)
  )
)

;; read only functions

;; Get property details
(define-read-only (get-property (property-id uint))
  (map-get? properties { property-id: property-id })
)

;; Get investor share balance
(define-read-only (get-share-balance (property-id uint) (investor principal))
  (map-get? share-balances { property-id: property-id, owner: investor })
)

;; Get investor portfolio summary
(define-read-only (get-investor-portfolio (investor principal))
  (map-get? investor-totals { investor: investor })
)

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

;; Calculate claimable rental income
(define-read-only (get-claimable-income (property-id uint) (investor principal))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) ERR-NOT-FOUND))
      (balance (unwrap! (map-get? share-balances { property-id: property-id, owner: investor }) ERR-NOT-FOUND))
    )
    (ok (/ (* (get rental-income-pool property) (get shares balance)) 
           (get total-shares property)))
  )
)

;; Get current property count
(define-read-only (get-property-count)
  (- (var-get next-property-id) u1)
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-properties: (- (var-get next-property-id) u1),
    total-proposals: (- (var-get next-proposal-id) u1),
    platform-fee-rate: (var-get platform-fee-rate),
    minimum-investment: (var-get minimum-investment)
  }
)

;; private functions

;; Calculate ownership percentage
(define-private (calculate-ownership-percentage (shares uint) (total-shares uint))
  (if (is-eq total-shares u0)
    u0
    (* (/ shares total-shares) u10000) ;; Return as basis points (10000 = 100%)
  )
)

;; Decentralized Crowdfunding Platform - Campaign Manager Contract
;; A comprehensive campaign management system for trustless crowdfunding

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-campaign-not-found (err u104))
(define-constant err-campaign-ended (err u105))
(define-constant err-campaign-not-ended (err u106))
(define-constant err-already-contributed (err u107))
(define-constant err-insufficient-funds (err u108))
(define-constant err-goal-not-reached (err u109))
(define-constant err-already-claimed (err u110))
(define-constant err-invalid-campaign-state (err u111))
(define-constant err-milestone-not-found (err u112))

;; Campaign States
(define-constant campaign-state-draft u0)
(define-constant campaign-state-active u1)
(define-constant campaign-state-successful u2)
(define-constant campaign-state-failed u3)
(define-constant campaign-state-cancelled u4)

;; Campaign Types
(define-constant campaign-type-all-or-nothing u1)
(define-constant campaign-type-flexible u2)
(define-constant campaign-type-milestone u3)

;; Platform fee (2.5%)
(define-constant platform-fee-rate u250) ;; 2.5% as basis points (250/10000)
(define-constant fee-denominator u10000)

;; Data Variables
(define-data-var next-campaign-id uint u1)
(define-data-var next-milestone-id uint u1)
(define-data-var platform-fee-collected uint u0)
(define-data-var total-campaigns-created uint u0)
(define-data-var total-funds-raised uint u0)

;; Data Maps - Campaign Management
(define-map campaigns
  { campaign-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    funding-goal: uint,
    current-funding: uint,
    campaign-type: uint,
    start-time: uint,
    end-time: uint,
    state: uint,
    backer-count: uint,
    milestone-count: uint,
    funds-withdrawn: uint,
    created-at: uint
  }
)

;; Campaign creator lookup
(define-map campaigns-by-creator
  { creator: principal }
  { campaign-ids: (list 50 uint) }
)

;; Contribution tracking
(define-map contributions
  { campaign-id: uint, backer: principal }
  {
    amount: uint,
    timestamp: uint,
    claimed: bool,
    refunded: bool
  }
)

;; Campaign backers
(define-map campaign-backers
  { campaign-id: uint }
  { backers: (list 100 principal), total-backers: uint }
)

;; Milestone management
(define-map milestones
  { milestone-id: uint }
  {
    campaign-id: uint,
    title: (string-ascii 100),
    description: (string-ascii 300),
    funding-percentage: uint,
    completed: bool,
    completion-date: (optional uint),
    funds-released: uint
  }
)

;; Campaign milestones index
(define-map campaign-milestones
  { campaign-id: uint }
  { milestone-ids: (list 20 uint) }
)

;; Reward tiers
(define-map reward-tiers
  { campaign-id: uint, tier-level: uint }
  {
    minimum-contribution: uint,
    title: (string-ascii 100),
    description: (string-ascii 300),
    reward-type: uint,  ;; 1=physical, 2=digital, 3=experience, 4=equity
    estimated-delivery: uint,
    max-backers: (optional uint),
    current-backers: uint
  }
)

;; Backer rewards tracking
(define-map backer-rewards
  { campaign-id: uint, backer: principal }
  {
    tier-level: uint,
    claimed: bool,
    fulfillment-status: uint  ;; 1=pending, 2=shipped, 3=delivered, 4=completed
  }
)

;; Platform statistics
(define-map platform-stats
  { stat-type: (string-ascii 20) }
  { value: uint, last-updated: uint }
)

;; ========================================
;; CAMPAIGN CREATION FUNCTIONS
;; ========================================

;; Create new campaign
(define-public (create-campaign
  (title (string-ascii 100))
  (description (string-ascii 500))
  (category (string-ascii 50))
  (funding-goal uint)
  (campaign-type uint)
  (duration-days uint))
  (let (
    (campaign-id (var-get next-campaign-id))
    (end-time (+ stacks-block-height (* duration-days u144))) ;; Assuming ~144 blocks per day
  )
    (asserts! (> funding-goal u0) err-invalid-input)
    (asserts! (> duration-days u0) err-invalid-input)
    (asserts! (and (>= campaign-type u1) (<= campaign-type u3)) err-invalid-input)
    (asserts! (> (len title) u0) err-invalid-input)
    
    ;; Create the campaign
    (map-set campaigns
      { campaign-id: campaign-id }
      {
        creator: tx-sender,
        title: title,
        description: description,
        category: category,
        funding-goal: funding-goal,
        current-funding: u0,
        campaign-type: campaign-type,
        start-time: stacks-block-height,
        end-time: end-time,
        state: campaign-state-active,
        backer-count: u0,
        milestone-count: u0,
        funds-withdrawn: u0,
        created-at: stacks-block-height
      })
    
    ;; Initialize campaign backers
    (map-set campaign-backers
      { campaign-id: campaign-id }
      { backers: (list), total-backers: u0 })
    
    ;; Update creator's campaign list
    (let ((creator-campaigns (default-to { campaign-ids: (list) } (map-get? campaigns-by-creator { creator: tx-sender }))))
      (let ((updated-ids (unwrap! (as-max-len? (append (get campaign-ids creator-campaigns) campaign-id) u50) err-invalid-input)))
        (map-set campaigns-by-creator
          { creator: tx-sender }
          { campaign-ids: updated-ids })))
    
    ;; Update global counters
    (var-set next-campaign-id (+ campaign-id u1))
    (var-set total-campaigns-created (+ (var-get total-campaigns-created) u1))
    
    (ok campaign-id)))

;; Add milestone to campaign (milestone-based campaigns only)
(define-public (add-milestone
  (campaign-id uint)
  (title (string-ascii 100))
  (description (string-ascii 300))
  (funding-percentage uint))
  (let (
    (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-campaign-not-found))
    (milestone-id (var-get next-milestone-id))
  )
    (asserts! (is-eq tx-sender (get creator campaign)) err-unauthorized)
    (asserts! (is-eq (get campaign-type campaign) campaign-type-milestone) err-invalid-input)
    (asserts! (is-eq (get state campaign) campaign-state-draft) err-invalid-campaign-state)
    (asserts! (and (> funding-percentage u0) (<= funding-percentage u100)) err-invalid-input)
    
    ;; Create the milestone
    (map-set milestones
      { milestone-id: milestone-id }
      {
        campaign-id: campaign-id,
        title: title,
        description: description,
        funding-percentage: funding-percentage,
        completed: false,
        completion-date: none,
        funds-released: u0
      })
    
    ;; Update campaign milestone list
    (let ((campaign-milestones-data (default-to { milestone-ids: (list) } (map-get? campaign-milestones { campaign-id: campaign-id }))))
      (let ((updated-milestone-ids (unwrap! (as-max-len? (append (get milestone-ids campaign-milestones-data) milestone-id) u20) err-invalid-input)))
        (map-set campaign-milestones
          { campaign-id: campaign-id }
          { milestone-ids: updated-milestone-ids })))
    
    ;; Update campaign milestone count
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign { milestone-count: (+ (get milestone-count campaign) u1) }))
    
    (var-set next-milestone-id (+ milestone-id u1))
    (ok milestone-id)))

;; Add reward tier to campaign
(define-public (add-reward-tier
  (campaign-id uint)
  (tier-level uint)
  (minimum-contribution uint)
  (title (string-ascii 100))
  (description (string-ascii 300))
  (reward-type uint)
  (estimated-delivery uint)
  (max-backers (optional uint)))
  (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-campaign-not-found)))
    (asserts! (is-eq tx-sender (get creator campaign)) err-unauthorized)
    (asserts! (is-eq (get state campaign) campaign-state-draft) err-invalid-campaign-state)
    (asserts! (> minimum-contribution u0) err-invalid-input)
    (asserts! (and (>= reward-type u1) (<= reward-type u4)) err-invalid-input)
    
    (map-set reward-tiers
      { campaign-id: campaign-id, tier-level: tier-level }
      {
        minimum-contribution: minimum-contribution,
        title: title,
        description: description,
        reward-type: reward-type,
        estimated-delivery: estimated-delivery,
        max-backers: max-backers,
        current-backers: u0
      })
    
    (ok true)))

;; ========================================
;; CONTRIBUTION FUNCTIONS
;; ========================================

;; Contribute to campaign
(define-public (contribute-to-campaign (campaign-id uint) (amount uint))
  (let (
    (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-campaign-not-found))
    (existing-contribution (map-get? contributions { campaign-id: campaign-id, backer: tx-sender }))
    (backers-data (unwrap! (map-get? campaign-backers { campaign-id: campaign-id }) err-not-found))
  )
    (asserts! (is-eq (get state campaign) campaign-state-active) err-invalid-campaign-state)
    (asserts! (<= stacks-block-height (get end-time campaign)) err-campaign-ended)
    (asserts! (> amount u0) err-invalid-input)
    (asserts! (is-none existing-contribution) err-already-contributed)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Record contribution
    (map-set contributions
      { campaign-id: campaign-id, backer: tx-sender }
      {
        amount: amount,
        timestamp: stacks-block-height,
        claimed: false,
        refunded: false
      })
    
    ;; Add backer to campaign
    (let ((updated-backers (unwrap! (as-max-len? (append (get backers backers-data) tx-sender) u100) err-invalid-input)))
      (map-set campaign-backers
        { campaign-id: campaign-id }
        {
          backers: updated-backers,
          total-backers: (+ (get total-backers backers-data) u1)
        }))
    
    ;; Update campaign funding
    (let ((new-funding (+ (get current-funding campaign) amount)))
      (map-set campaigns
        { campaign-id: campaign-id }
        (merge campaign {
          current-funding: new-funding,
          backer-count: (+ (get backer-count campaign) u1)
        }))
      
      ;; Check if goal is reached
      (if (>= new-funding (get funding-goal campaign))
        (map-set campaigns
          { campaign-id: campaign-id }
          (merge campaign {
            current-funding: new-funding,
            backer-count: (+ (get backer-count campaign) u1),
            state: campaign-state-successful
          }))
        true))
    
    ;; Update global stats
    (var-set total-funds-raised (+ (var-get total-funds-raised) amount))
    
    (ok true)))

;; ========================================
;; CAMPAIGN LIFECYCLE FUNCTIONS
;; ========================================

;; Finalize campaign (called when campaign ends)
(define-public (finalize-campaign (campaign-id uint))
  (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-campaign-not-found)))
    (asserts! (> stacks-block-height (get end-time campaign)) err-campaign-not-ended)
    (asserts! (is-eq (get state campaign) campaign-state-active) err-invalid-campaign-state)
    
    ;; Determine final state based on funding goal and campaign type
    (let ((goal-reached (>= (get current-funding campaign) (get funding-goal campaign))))
      (if (or goal-reached (is-eq (get campaign-type campaign) campaign-type-flexible))
        (map-set campaigns
          { campaign-id: campaign-id }
          (merge campaign { state: campaign-state-successful }))
        (map-set campaigns
          { campaign-id: campaign-id }
          (merge campaign { state: campaign-state-failed }))))
    
    (ok true)))

;; Withdraw funds (creators only, for successful campaigns)
(define-public (withdraw-campaign-funds (campaign-id uint))
  (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-campaign-not-found)))
    (asserts! (is-eq tx-sender (get creator campaign)) err-unauthorized)
    (asserts! (is-eq (get state campaign) campaign-state-successful) err-invalid-campaign-state)
    
    (let (
      (withdrawable-amount (- (get current-funding campaign) (get funds-withdrawn campaign)))
      (platform-fee (/ (* withdrawable-amount platform-fee-rate) fee-denominator))
      (creator-amount (- withdrawable-amount platform-fee))
    )
      (asserts! (> withdrawable-amount u0) err-insufficient-funds)
      
      ;; Transfer funds to creator
      (try! (as-contract (stx-transfer? creator-amount tx-sender (get creator campaign))))
      
      ;; Collect platform fee
      (var-set platform-fee-collected (+ (var-get platform-fee-collected) platform-fee))
      
      ;; Update campaign
      (map-set campaigns
        { campaign-id: campaign-id }
        (merge campaign { funds-withdrawn: (get current-funding campaign) }))
      
      (ok creator-amount))))

;; Claim refund (backers only, for failed campaigns)
(define-public (claim-refund (campaign-id uint))
  (let (
    (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-campaign-not-found))
    (contribution (unwrap! (map-get? contributions { campaign-id: campaign-id, backer: tx-sender }) err-not-found))
  )
    (asserts! (is-eq (get state campaign) campaign-state-failed) err-invalid-campaign-state)
    (asserts! (not (get refunded contribution)) err-already-claimed)
    
    ;; Update contribution as refunded
    (map-set contributions
      { campaign-id: campaign-id, backer: tx-sender }
      (merge contribution { refunded: true }))
    
    ;; Transfer refund to backer
    (try! (as-contract (stx-transfer? (get amount contribution) tx-sender tx-sender)))
    
    (ok (get amount contribution))))

;; ========================================
;; QUERY FUNCTIONS
;; ========================================

;; Get campaign details
(define-read-only (get-campaign (campaign-id uint))
  (map-get? campaigns { campaign-id: campaign-id }))

;; Get campaign contribution
(define-read-only (get-contribution (campaign-id uint) (backer principal))
  (map-get? contributions { campaign-id: campaign-id, backer: backer }))

;; Get campaign backers
(define-read-only (get-campaign-backers (campaign-id uint))
  (map-get? campaign-backers { campaign-id: campaign-id }))

;; Get campaigns by creator
(define-read-only (get-campaigns-by-creator (creator principal))
  (map-get? campaigns-by-creator { creator: creator }))

;; Get milestone details
(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id }))

;; Get campaign milestones
(define-read-only (get-campaign-milestones (campaign-id uint))
  (map-get? campaign-milestones { campaign-id: campaign-id }))

;; Get reward tier
(define-read-only (get-reward-tier (campaign-id uint) (tier-level uint))
  (map-get? reward-tiers { campaign-id: campaign-id, tier-level: tier-level }))

;; Check if campaign is active
(define-read-only (is-campaign-active (campaign-id uint))
  (match (map-get? campaigns { campaign-id: campaign-id })
    campaign (and
      (is-eq (get state campaign) campaign-state-active)
      (<= stacks-block-height (get end-time campaign)))
    false))

;; Get platform statistics
(define-read-only (get-platform-stats)
  (ok {
    total-campaigns: (var-get total-campaigns-created),
    total-funds-raised: (var-get total-funds-raised),
    platform-fees-collected: (var-get platform-fee-collected),
    next-campaign-id: (var-get next-campaign-id)
  }))

;; ========================================
;; ADMIN FUNCTIONS
;; ========================================

;; Withdraw platform fees (owner only)
(define-public (withdraw-platform-fees)
  (let ((fee-amount (var-get platform-fee-collected)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> fee-amount u0) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? fee-amount tx-sender contract-owner)))
    (var-set platform-fee-collected u0)
    
    (ok fee-amount)))

;; Emergency pause/cancel campaign (owner only)
(define-public (emergency-cancel-campaign (campaign-id uint))
  (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) err-campaign-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign { state: campaign-state-cancelled }))
    
    (ok true)))


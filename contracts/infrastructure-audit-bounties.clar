;; Infrastructure Audit Bounties
;; Rewards for verifying operational status and accessibility compliance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u500))
(define-constant err-not-found (err u501))
(define-constant err-already-exists (err u502))
(define-constant err-invalid-data (err u503))
(define-constant err-unauthorized (err u504))
(define-constant err-insufficient-funds (err u505))
(define-constant err-already-claimed (err u506))

;; Audit Types: 1=Operational, 2=Accessibility, 3=Location, 4=UserExperience, 5=PhotoEvidence
;; Bounty Status: 1=Open, 2=Submitted, 3=Verified, 4=Paid, 5=Rejected

;; Data Variables
(define-data-var bounty-id-nonce uint u0)
(define-data-var audit-id-nonce uint u0)
(define-data-var total-bounties-paid uint u0)
(define-data-var bounty-pool-balance uint u0)

;; Data Maps
(define-map bounties
  { bounty-id: uint }
  {
    station-id: uint,
    audit-type: uint,
    reward-amount: uint,
    status: uint,
    created-at: uint,
    expires-at: uint,
    min-reputation: uint,
    description: (string-ascii 256)
  }
)

(define-map audit-submissions
  { audit-id: uint }
  {
    bounty-id: uint,
    auditor: principal,
    station-id: uint,
    audit-type: uint,
    findings: (string-ascii 512),
    photo-hash: (string-ascii 64),
    submitted-at: uint,
    verified-at: uint,
    status: uint,
    reward-paid: uint
  }
)

(define-map auditor-reputation
  { auditor: principal }
  {
    total-audits: uint,
    verified-audits: uint,
    rejected-audits: uint,
    reputation-score: uint,
    total-earned: uint
  }
)

(define-map station-bounties
  { station-id: uint, bounty-index: uint }
  { bounty-id: uint }
)

(define-map station-bounty-count
  { station-id: uint }
  { count: uint }
)

(define-map auditor-submissions
  { auditor: principal, submission-index: uint }
  { audit-id: uint }
)

(define-map auditor-submission-count
  { auditor: principal }
  { count: uint }
)

(define-map bounty-claims
  { bounty-id: uint, auditor: principal }
  { claimed: bool, audit-id: uint }
)

;; Read-only functions
(define-read-only (get-bounty (bounty-id uint))
  (map-get? bounties { bounty-id: bounty-id })
)

(define-read-only (get-audit-submission (audit-id uint))
  (map-get? audit-submissions { audit-id: audit-id })
)

(define-read-only (get-auditor-reputation (auditor principal))
  (default-to
    { total-audits: u0, verified-audits: u0, rejected-audits: u0, reputation-score: u100, total-earned: u0 }
    (map-get? auditor-reputation { auditor: auditor })
  )
)

(define-read-only (get-bounty-pool-balance)
  (ok (var-get bounty-pool-balance))
)

(define-read-only (get-total-bounties-paid)
  (ok (var-get total-bounties-paid))
)

(define-read-only (has-claimed-bounty (bounty-id uint) (auditor principal))
  (default-to false (get claimed (map-get? bounty-claims { bounty-id: bounty-id, auditor: auditor })))
)

(define-read-only (get-station-bounty-count (station-id uint))
  (default-to u0 (get count (map-get? station-bounty-count { station-id: station-id })))
)

(define-read-only (get-auditor-submission-count (auditor principal))
  (default-to u0 (get count (map-get? auditor-submission-count { auditor: auditor })))
)

(define-read-only (get-current-bounty-id)
  (ok (var-get bounty-id-nonce))
)

(define-read-only (get-current-audit-id)
  (ok (var-get audit-id-nonce))
)

;; Private functions
(define-private (is-valid-audit-type (audit-type uint))
  (and (>= audit-type u1) (<= audit-type u5))
)

(define-private (is-valid-bounty-status (status uint))
  (and (>= status u1) (<= status u5))
)

(define-private (calculate-reputation-score (verified uint) (rejected uint))
  (let
    (
      (total (+ verified rejected))
    )
    (if (> total u0)
      (/ (* verified u100) total)
      u100
    )
  )
)

(define-private (meets-reputation-requirement (auditor principal) (min-reputation uint))
  (let
    (
      (reputation (get-auditor-reputation auditor))
    )
    (>= (get reputation-score reputation) min-reputation)
  )
)

;; Public functions
(define-public (create-bounty
    (station-id uint)
    (audit-type uint)
    (reward-amount uint)
    (expires-in uint)
    (min-reputation uint)
    (description (string-ascii 256))
  )
  (let
    (
      (new-bounty-id (+ (var-get bounty-id-nonce) u1))
      (station-count (get-station-bounty-count station-id))
    )
    (asserts! (is-valid-audit-type audit-type) err-invalid-data)
    (asserts! (> reward-amount u0) err-invalid-data)
    (asserts! (<= min-reputation u100) err-invalid-data)
    
    (map-set bounties
      { bounty-id: new-bounty-id }
      {
        station-id: station-id,
        audit-type: audit-type,
        reward-amount: reward-amount,
        status: u1,
        created-at: stacks-block-height,
        expires-at: (+ stacks-block-height expires-in),
        min-reputation: min-reputation,
        description: description
      }
    )
    
    (map-set station-bounties
      { station-id: station-id, bounty-index: station-count }
      { bounty-id: new-bounty-id }
    )
    
    (map-set station-bounty-count
      { station-id: station-id }
      { count: (+ station-count u1) }
    )
    
    (var-set bounty-id-nonce new-bounty-id)
    (ok new-bounty-id)
  )
)

(define-public (submit-audit
    (bounty-id uint)
    (findings (string-ascii 512))
    (photo-hash (string-ascii 64))
  )
  (let
    (
      (bounty (unwrap! (map-get? bounties { bounty-id: bounty-id }) err-not-found))
      (new-audit-id (+ (var-get audit-id-nonce) u1))
      (auditor-rep (get-auditor-reputation tx-sender))
      (auditor-count (get-auditor-submission-count tx-sender))
    )
    (asserts! (is-eq (get status bounty) u1) err-invalid-data)
    (asserts! (< stacks-block-height (get expires-at bounty)) err-invalid-data)
    (asserts! (meets-reputation-requirement tx-sender (get min-reputation bounty)) err-unauthorized)
    (asserts! (not (has-claimed-bounty bounty-id tx-sender)) err-already-claimed)
    
    (map-set audit-submissions
      { audit-id: new-audit-id }
      {
        bounty-id: bounty-id,
        auditor: tx-sender,
        station-id: (get station-id bounty),
        audit-type: (get audit-type bounty),
        findings: findings,
        photo-hash: photo-hash,
        submitted-at: stacks-block-height,
        verified-at: u0,
        status: u2,
        reward-paid: u0
      }
    )
    
    (map-set bounty-claims
      { bounty-id: bounty-id, auditor: tx-sender }
      { claimed: true, audit-id: new-audit-id }
    )
    
    (map-set auditor-submissions
      { auditor: tx-sender, submission-index: auditor-count }
      { audit-id: new-audit-id }
    )
    
    (map-set auditor-submission-count
      { auditor: tx-sender }
      { count: (+ auditor-count u1) }
    )
    
    (map-set auditor-reputation
      { auditor: tx-sender }
      (merge auditor-rep {
        total-audits: (+ (get total-audits auditor-rep) u1)
      })
    )
    
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty { status: u2 })
    )
    
    (var-set audit-id-nonce new-audit-id)
    (ok new-audit-id)
  )
)

(define-public (verify-audit (audit-id uint))
  (let
    (
      (audit (unwrap! (map-get? audit-submissions { audit-id: audit-id }) err-not-found))
      (bounty (unwrap! (map-get? bounties { bounty-id: (get bounty-id audit) }) err-not-found))
      (auditor-rep (get-auditor-reputation (get auditor audit)))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status audit) u2) err-invalid-data)
    
    (map-set audit-submissions
      { audit-id: audit-id }
      (merge audit {
        status: u3,
        verified-at: stacks-block-height
      })
    )
    
    (map-set auditor-reputation
      { auditor: (get auditor audit) }
      (merge auditor-rep {
        verified-audits: (+ (get verified-audits auditor-rep) u1),
        reputation-score: (calculate-reputation-score 
          (+ (get verified-audits auditor-rep) u1)
          (get rejected-audits auditor-rep)
        )
      })
    )
    
    (map-set bounties
      { bounty-id: (get bounty-id audit) }
      (merge bounty { status: u3 })
    )
    
    (ok true)
  )
)

(define-public (pay-bounty (audit-id uint))
  (let
    (
      (audit (unwrap! (map-get? audit-submissions { audit-id: audit-id }) err-not-found))
      (bounty (unwrap! (map-get? bounties { bounty-id: (get bounty-id audit) }) err-not-found))
      (auditor-rep (get-auditor-reputation (get auditor audit)))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status audit) u3) err-invalid-data)
    (asserts! (>= (var-get bounty-pool-balance) (get reward-amount bounty)) err-insufficient-funds)
    
    (map-set audit-submissions
      { audit-id: audit-id }
      (merge audit {
        status: u4,
        reward-paid: (get reward-amount bounty)
      })
    )
    
    (map-set bounties
      { bounty-id: (get bounty-id audit) }
      (merge bounty { status: u4 })
    )
    
    (map-set auditor-reputation
      { auditor: (get auditor audit) }
      (merge auditor-rep {
        total-earned: (+ (get total-earned auditor-rep) (get reward-amount bounty))
      })
    )
    
    (var-set bounty-pool-balance (- (var-get bounty-pool-balance) (get reward-amount bounty)))
    (var-set total-bounties-paid (+ (var-get total-bounties-paid) (get reward-amount bounty)))
    
    (ok true)
  )
)

(define-public (reject-audit (audit-id uint) (reason (string-ascii 256)))
  (let
    (
      (audit (unwrap! (map-get? audit-submissions { audit-id: audit-id }) err-not-found))
      (bounty (unwrap! (map-get? bounties { bounty-id: (get bounty-id audit) }) err-not-found))
      (auditor-rep (get-auditor-reputation (get auditor audit)))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status audit) u2) err-invalid-data)
    
    (map-set audit-submissions
      { audit-id: audit-id }
      (merge audit { status: u5 })
    )
    
    (map-set auditor-reputation
      { auditor: (get auditor audit) }
      (merge auditor-rep {
        rejected-audits: (+ (get rejected-audits auditor-rep) u1),
        reputation-score: (calculate-reputation-score 
          (get verified-audits auditor-rep)
          (+ (get rejected-audits auditor-rep) u1)
        )
      })
    )
    
    (map-set bounties
      { bounty-id: (get bounty-id audit) }
      (merge bounty { status: u1 })
    )
    
    (ok true)
  )
)

(define-public (fund-bounty-pool (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-data)
    (var-set bounty-pool-balance (+ (var-get bounty-pool-balance) amount))
    (ok true)
  )
)

(define-public (withdraw-from-pool (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= (var-get bounty-pool-balance) amount) err-insufficient-funds)
    (var-set bounty-pool-balance (- (var-get bounty-pool-balance) amount))
    (ok true)
  )
)

;; title: infrastructure-audit-bounties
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


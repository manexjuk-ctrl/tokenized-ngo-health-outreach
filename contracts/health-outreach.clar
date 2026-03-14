;; title: health-outreach
;; version: 1.0.0
;; summary: Tokenized NGO Health Outreach Missions - Sponsors release funds after verified outreach
;; description: A smart contract system that manages health outreach missions with transparent funding,
;; verification, and automated fund distribution upon completion of verified activities.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-mission (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-mission-not-active (err u104))
(define-constant err-already-sponsored (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-mission-not-found (err u107))
(define-constant err-already-verified (err u108))
(define-constant err-not-verifier (err u109))
(define-constant err-invalid-status (err u110))
(define-constant err-funding-incomplete (err u111))
(define-constant err-deadline-passed (err u112))
(define-constant err-no-sponsorship (err u113))
(define-constant err-already-claimed (err u114))
(define-constant err-verification-pending (err u115))

(define-constant status-registered u1)
(define-constant status-active u2)
(define-constant status-completed u3)
(define-constant status-verified u4)
(define-constant status-funded u5)
(define-constant status-cancelled u6)

(define-constant min-funding-amount u1000000)
(define-constant platform-fee-percent u3)

;; Data Variables
(define-data-var mission-counter uint u0)
(define-data-var outreach-event-counter uint u0)
(define-data-var verification-counter uint u0)
(define-data-var platform-fees-collected uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map missions
  uint
  {
    ngo: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    target-funding: uint,
    current-funding: uint,
    deadline: uint,
    status: uint,
    beneficiary-count: uint,
    location: (string-ascii 100),
    created-at: uint,
    verified-at: uint
  }
)

(define-map sponsorships
  { mission-id: uint, sponsor: principal }
  {
    amount: uint,
    pledged-at: uint,
    claimed: bool
  }
)

(define-map outreach-events
  uint
  {
    mission-id: uint,
    event-date: uint,
    location: (string-ascii 100),
    participants: uint,
    services-provided: (string-ascii 200),
    medical-staff: uint,
    submitted-by: principal,
    submitted-at: uint
  }
)

(define-map verification-records
  uint
  {
    mission-id: uint,
    event-id: uint,
    verifier: principal,
    evidence-hash: (string-ascii 64),
    verification-notes: (string-ascii 300),
    approved: bool,
    verified-at: uint
  }
)

(define-map verifiers principal bool)
(define-map mission-sponsors uint (list 200 principal))
(define-map ngo-missions principal (list 50 uint))
(define-map sponsor-total-contributions principal uint)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-verifier (user principal))
  (default-to false (map-get? verifiers user))
)

(define-private (is-mission-ngo (mission-id uint))
  (match (map-get? missions mission-id)
    mission (is-eq tx-sender (get ngo mission))
    false
  )
)

;; Admin Functions
(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-set verifiers verifier true))
  )
)

(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-delete verifiers verifier))
  )
)

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (var-set contract-paused (not (var-get contract-paused))))
  )
)

(define-public (withdraw-platform-fees (recipient principal))
  (let
    (
      (fees (var-get platform-fees-collected))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (> fees u0) err-insufficient-funds)
    (try! (as-contract (stx-transfer? fees tx-sender recipient)))
    (var-set platform-fees-collected u0)
    (ok fees)
  )
)

;; Mission Management
(define-public (register-mission
    (title (string-ascii 100))
    (description (string-ascii 500))
    (target-funding uint)
    (deadline uint)
    (location (string-ascii 100))
  )
  (let
    (
      (mission-id (+ (var-get mission-counter) u1))
      (current-height burn-block-height)
    )
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (>= target-funding min-funding-amount) err-invalid-amount)
    (asserts! (> deadline current-height) err-deadline-passed)
    
    (map-set missions mission-id {
      ngo: tx-sender,
      title: title,
      description: description,
      target-funding: target-funding,
      current-funding: u0,
      deadline: deadline,
      status: status-registered,
      beneficiary-count: u0,
      location: location,
      created-at: current-height,
      verified-at: u0
    })
    
    (var-set mission-counter mission-id)
    (ok mission-id)
  )
)

(define-public (sponsor-mission (mission-id uint) (amount uint))
  (let
    (
      (mission (unwrap! (map-get? missions mission-id) err-mission-not-found))
      (existing-sponsorship (map-get? sponsorships { mission-id: mission-id, sponsor: tx-sender }))
      (new-total (+ (get current-funding mission) amount))
    )
    (asserts! (not (var-get contract-paused)) err-not-authorized)
    (asserts! (is-none existing-sponsorship) err-already-sponsored)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-eq (get status mission) status-registered) err-invalid-status)
    (asserts! (<= burn-block-height (get deadline mission)) err-deadline-passed)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set sponsorships
      { mission-id: mission-id, sponsor: tx-sender }
      {
        amount: amount,
        pledged-at: burn-block-height,
        claimed: false
      }
    )
    
    (map-set missions mission-id (merge mission { current-funding: new-total }))
    
    (map-set sponsor-total-contributions
      tx-sender
      (+ (default-to u0 (map-get? sponsor-total-contributions tx-sender)) amount)
    )
    
    (if (>= new-total (get target-funding mission))
      (map-set missions mission-id (merge mission { 
        current-funding: new-total,
        status: status-active 
      }))
      true
    )
    
    (ok true)
  )
)

(define-public (submit-outreach-event
    (mission-id uint)
    (event-date uint)
    (location (string-ascii 100))
    (participants uint)
    (services-provided (string-ascii 200))
    (medical-staff uint)
  )
  (let
    (
      (mission (unwrap! (map-get? missions mission-id) err-mission-not-found))
      (event-id (+ (var-get outreach-event-counter) u1))
    )
    (asserts! (is-mission-ngo mission-id) err-not-authorized)
    (asserts! (is-eq (get status mission) status-active) err-mission-not-active)
    (asserts! (> participants u0) err-invalid-amount)
    
    (map-set outreach-events event-id {
      mission-id: mission-id,
      event-date: event-date,
      location: location,
      participants: participants,
      services-provided: services-provided,
      medical-staff: medical-staff,
      submitted-by: tx-sender,
      submitted-at: burn-block-height
    })
    
    (var-set outreach-event-counter event-id)
    (ok event-id)
  )
)

(define-public (complete-mission (mission-id uint) (total-beneficiaries uint))
  (let
    (
      (mission (unwrap! (map-get? missions mission-id) err-mission-not-found))
    )
    (asserts! (is-mission-ngo mission-id) err-not-authorized)
    (asserts! (is-eq (get status mission) status-active) err-invalid-status)
    (asserts! (> total-beneficiaries u0) err-invalid-amount)
    
    (map-set missions mission-id (merge mission {
      status: status-completed,
      beneficiary-count: total-beneficiaries
    }))
    
    (ok true)
  )
)

(define-public (verify-mission
    (mission-id uint)
    (event-id uint)
    (evidence-hash (string-ascii 64))
    (verification-notes (string-ascii 300))
    (approved bool)
  )
  (let
    (
      (mission (unwrap! (map-get? missions mission-id) err-mission-not-found))
      (verification-id (+ (var-get verification-counter) u1))
    )
    (asserts! (is-verifier tx-sender) err-not-verifier)
    (asserts! (is-eq (get status mission) status-completed) err-invalid-status)
    
    (map-set verification-records verification-id {
      mission-id: mission-id,
      event-id: event-id,
      verifier: tx-sender,
      evidence-hash: evidence-hash,
      verification-notes: verification-notes,
      approved: approved,
      verified-at: burn-block-height
    })
    
    (if approved
      (map-set missions mission-id (merge mission {
        status: status-verified,
        verified-at: burn-block-height
      }))
      (map-set missions mission-id (merge mission { status: status-cancelled }))
    )
    
    (var-set verification-counter verification-id)
    (ok verification-id)
  )
)

(define-public (release-funds (mission-id uint))
  (let
    (
      (mission (unwrap! (map-get? missions mission-id) err-mission-not-found))
      (total-funds (get current-funding mission))
      (platform-fee (/ (* total-funds platform-fee-percent) u100))
      (ngo-amount (- total-funds platform-fee))
    )
    (asserts! (is-eq (get status mission) status-verified) err-invalid-status)
    (asserts! (> total-funds u0) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? ngo-amount tx-sender (get ngo mission))))
    
    (var-set platform-fees-collected (+ (var-get platform-fees-collected) platform-fee))
    
    (map-set missions mission-id (merge mission { status: status-funded }))
    
    (ok ngo-amount)
  )
)

(define-public (refund-sponsor (mission-id uint))
  (let
    (
      (mission (unwrap! (map-get? missions mission-id) err-mission-not-found))
      (sponsorship (unwrap! (map-get? sponsorships { mission-id: mission-id, sponsor: tx-sender }) err-no-sponsorship))
      (refund-amount (get amount sponsorship))
    )
    (asserts! (is-eq (get status mission) status-cancelled) err-invalid-status)
    (asserts! (not (get claimed sponsorship)) err-already-claimed)
    
    (try! (as-contract (stx-transfer? refund-amount tx-sender tx-sender)))
    
    (map-set sponsorships
      { mission-id: mission-id, sponsor: tx-sender }
      (merge sponsorship { claimed: true })
    )
    
    (ok refund-amount)
  )
)

;; Read-Only Functions
(define-read-only (get-mission (mission-id uint))
  (map-get? missions mission-id)
)

(define-read-only (get-sponsorship (mission-id uint) (sponsor principal))
  (map-get? sponsorships { mission-id: mission-id, sponsor: sponsor })
)

(define-read-only (get-outreach-event (event-id uint))
  (map-get? outreach-events event-id)
)

(define-read-only (get-verification-record (verification-id uint))
  (map-get? verification-records verification-id)
)

(define-read-only (get-mission-counter)
  (ok (var-get mission-counter))
)

(define-read-only (get-event-counter)
  (ok (var-get outreach-event-counter))
)

(define-read-only (get-verification-counter)
  (ok (var-get verification-counter))
)

(define-read-only (get-platform-fees)
  (ok (var-get platform-fees-collected))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (check-verifier (user principal))
  (ok (is-verifier user))
)

(define-read-only (get-sponsor-contributions (sponsor principal))
  (ok (default-to u0 (map-get? sponsor-total-contributions sponsor)))
)

(define-read-only (get-mission-funding-status (mission-id uint))
  (match (map-get? missions mission-id)
    mission (ok {
      current: (get current-funding mission),
      target: (get target-funding mission),
      percentage: (/ (* (get current-funding mission) u100) (get target-funding mission)),
      status: (get status mission)
    })
    err-mission-not-found
  )
)


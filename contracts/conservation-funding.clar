;; conservation-funding
;; Manages conservation project funding, tracks impact metrics, and distributes returns based on verified outcomes

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-project-not-found (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-milestone (err u105))
(define-constant err-milestone-not-ready (err u106))
(define-constant err-already-funded (err u107))
(define-constant err-project-inactive (err u108))
(define-constant err-invalid-amount (err u109))
(define-constant err-milestone-not-found (err u110))
(define-constant err-cannot-withdraw (err u111))

;; Project status constants
(define-constant status-pending u1)
(define-constant status-active u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Variables
(define-data-var project-nonce uint u0)
(define-data-var milestone-nonce uint u0)
(define-data-var total-funds-raised uint u0)
(define-data-var total-projects uint u0)

;; Data Maps

;; Stores conservation projects
(define-map projects
  uint
  {
    organization: principal,
    name: (string-ascii 100),
    description: (string-ascii 256),
    target-amount: uint,
    raised-amount: uint,
    status: uint,
    created-at: uint,
    location: (string-ascii 100),
    impact-type: (string-ascii 50)
  }
)

;; Stores project milestones
(define-map milestones
  uint
  {
    project-id: uint,
    description: (string-ascii 256),
    target-metric: uint,
    achieved-metric: uint,
    funding-percentage: uint,
    verified: bool,
    completed-at: (optional uint)
  }
)

;; Maps project to milestone IDs
(define-map project-milestones
  uint
  (list 50 uint)
)

;; Stores investor contributions
(define-map contributions
  { project-id: uint, investor: principal }
  {
    amount: uint,
    contributed-at: uint,
    tokens-received: uint
  }
)

;; Maps investor to their project IDs
(define-map investor-projects
  principal
  (list 100 uint)
)

;; Stores impact metrics
(define-map impact-metrics
  { project-id: uint, metric-type: (string-ascii 50) }
  {
    value: uint,
    verified-at: uint,
    verifier: principal
  }
)

;; Tracks verified organizations
(define-map verified-organizations
  principal
  {
    name: (string-ascii 100),
    verified-at: uint,
    active: bool,
    projects-created: uint
  }
)

;; Public Functions

;; Verify a conservation organization
(define-public (verify-organization (org principal) (name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? verified-organizations org)) err-already-exists)
    (map-set verified-organizations org {
      name: name,
      verified-at: block-height,
      active: true,
      projects-created: u0
    })
    (ok true)
  )
)

;; Register a new conservation project
(define-public (register-project
  (name (string-ascii 100))
  (description (string-ascii 256))
  (target-amount uint)
  (location (string-ascii 100))
  (impact-type (string-ascii 50))
)
  (let
    (
      (org-data (unwrap! (map-get? verified-organizations tx-sender) err-not-authorized))
      (project-id (var-get project-nonce))
    )
    (asserts! (get active org-data) err-not-authorized)
    (asserts! (> target-amount u0) err-invalid-amount)
    
    (map-set projects project-id {
      organization: tx-sender,
      name: name,
      description: description,
      target-amount: target-amount,
      raised-amount: u0,
      status: status-pending,
      created-at: block-height,
      location: location,
      impact-type: impact-type
    })
    
    (map-set verified-organizations tx-sender
      (merge org-data { projects-created: (+ (get projects-created org-data) u1) })
    )
    
    (var-set project-nonce (+ project-id u1))
    (var-set total-projects (+ (var-get total-projects) u1))
    
    (ok project-id)
  )
)

;; Add milestone to project
(define-public (add-milestone
  (project-id uint)
  (description (string-ascii 256))
  (target-metric uint)
  (funding-percentage uint)
)
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-project-not-found))
      (milestone-id (var-get milestone-nonce))
      (project-milestone-list (default-to (list) (map-get? project-milestones project-id)))
    )
    (asserts! (is-eq tx-sender (get organization project)) err-not-authorized)
    (asserts! (<= funding-percentage u100) err-invalid-amount)
    
    (map-set milestones milestone-id {
      project-id: project-id,
      description: description,
      target-metric: target-metric,
      achieved-metric: u0,
      funding-percentage: funding-percentage,
      verified: false,
      completed-at: none
    })
    
    (map-set project-milestones project-id
      (unwrap! (as-max-len? (append project-milestone-list milestone-id) u50) err-invalid-milestone)
    )
    
    (var-set milestone-nonce (+ milestone-id u1))
    (ok milestone-id)
  )
)

;; Invest in a conservation project
(define-public (invest-in-project (project-id uint) (amount uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-project-not-found))
      (investor-project-list (default-to (list) (map-get? investor-projects tx-sender)))
      (existing-contribution (map-get? contributions { project-id: project-id, investor: tx-sender }))
    )
    (asserts! (>= (get status project) status-active) err-project-inactive)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update contribution
    (match existing-contribution
      existing
        (map-set contributions { project-id: project-id, investor: tx-sender }
          (merge existing {
            amount: (+ (get amount existing) amount),
            tokens-received: (+ (get tokens-received existing) amount)
          })
        )
      (begin
        (map-set contributions { project-id: project-id, investor: tx-sender } {
          amount: amount,
          contributed-at: block-height,
          tokens-received: amount
        })
        (map-set investor-projects tx-sender
          (unwrap! (as-max-len? (append investor-project-list project-id) u100) err-cannot-withdraw)
        )
      )
    )
    
    ;; Update project raised amount
    (map-set projects project-id
      (merge project {
        raised-amount: (+ (get raised-amount project) amount),
        status: status-active
      })
    )
    
    (var-set total-funds-raised (+ (var-get total-funds-raised) amount))
    (ok true)
  )
)

;; Verify milestone achievement
(define-public (verify-milestone (milestone-id uint) (achieved-metric uint))
  (let
    ((milestone (unwrap! (map-get? milestones milestone-id) err-milestone-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= achieved-metric (get target-metric milestone)) err-milestone-not-ready)
    
    (map-set milestones milestone-id
      (merge milestone {
        achieved-metric: achieved-metric,
        verified: true,
        completed-at: (some block-height)
      })
    )
    (ok true)
  )
)

;; Release milestone funds
(define-public (release-milestone-funds (milestone-id uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones milestone-id) err-milestone-not-found))
      (project (unwrap! (map-get? projects (get project-id milestone)) err-project-not-found))
      (release-amount (/ (* (get raised-amount project) (get funding-percentage milestone)) u100))
    )
    (asserts! (get verified milestone) err-milestone-not-ready)
    (asserts! (is-eq tx-sender (get organization project)) err-not-authorized)
    
    ;; Transfer funds from contract to organization
    (try! (as-contract (stx-transfer? release-amount tx-sender (get organization project))))
    
    (ok release-amount)
  )
)

;; Record impact metric
(define-public (record-impact-metric
  (project-id uint)
  (metric-type (string-ascii 50))
  (value uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? projects project-id)) err-project-not-found)
    
    (map-set impact-metrics { project-id: project-id, metric-type: metric-type } {
      value: value,
      verified-at: block-height,
      verifier: tx-sender
    })
    (ok true)
  )
)

;; Complete project
(define-public (complete-project (project-id uint))
  (let
    ((project (unwrap! (map-get? projects project-id) err-project-not-found)))
    (asserts! (is-eq tx-sender (get organization project)) err-not-authorized)
    
    (map-set projects project-id
      (merge project { status: status-completed })
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get project details
(define-read-only (get-project (project-id uint))
  (ok (unwrap! (map-get? projects project-id) err-project-not-found))
)

;; Get milestone details
(define-read-only (get-milestone (milestone-id uint))
  (ok (unwrap! (map-get? milestones milestone-id) err-milestone-not-found))
)

;; Get project milestones
(define-read-only (get-project-milestones (project-id uint))
  (ok (default-to (list) (map-get? project-milestones project-id)))
)

;; Get contribution
(define-read-only (get-contribution (project-id uint) (investor principal))
  (ok (map-get? contributions { project-id: project-id, investor: investor }))
)

;; Get investor projects
(define-read-only (get-investor-projects (investor principal))
  (ok (default-to (list) (map-get? investor-projects investor)))
)

;; Get impact metric
(define-read-only (get-impact-metric (project-id uint) (metric-type (string-ascii 50)))
  (ok (map-get? impact-metrics { project-id: project-id, metric-type: metric-type }))
)

;; Check if organization is verified
(define-read-only (is-verified-organization (org principal))
  (match (map-get? verified-organizations org)
    data (ok (get active data))
    (ok false)
  )
)

;; Get organization info
(define-read-only (get-organization-info (org principal))
  (ok (map-get? verified-organizations org))
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  (ok {
    total-projects: (var-get total-projects),
    total-funds-raised: (var-get total-funds-raised),
    total-milestones: (var-get milestone-nonce)
  })
)

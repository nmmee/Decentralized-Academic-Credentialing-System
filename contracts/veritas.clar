;; Veritas Archive Protocol - A decentralized knowledge verification and academic credentialing system
;; where institutions can issue credentials, scholars can verify knowledge claims, and reviewers validate academic work

;; Constants
(define-constant protocol-registrar tx-sender)
(define-constant credential-status-proposed u0)
(define-constant credential-status-under-review u1)
(define-constant credential-status-verified u2)
(define-constant credential-status-rejected u3)
(define-constant credential-status-contested u4)

;; Error constants
(define-constant ERROR_UNAUTHORIZED_REVIEWER (err u100))
(define-constant ERROR_INVALID_CREDENTIAL_STATUS (err u101))
(define-constant ERROR_INSUFFICIENT_STAKE (err u102))
(define-constant ERROR_CREDENTIAL_ALREADY_EXISTS (err u103))
(define-constant ERROR_CREDENTIAL_NOT_FOUND (err u104))
(define-constant ERROR_INVALID_CRITERION_INDEX (err u105))
(define-constant ERROR_INVALID_INPUT (err u106))
(define-constant ERROR_INVALID_REVIEWER_ADDRESS (err u107))
(define-constant ERROR_INVALID_CRITERIA_DATA (err u108))

;; Data structures
(define-map credential-registry
    { credential-id: uint }
    {
        reviewer-address: principal,
        issuer-address: principal,
        stake-amount: uint,
        credential-status: uint,
        submission-block: uint,
        review-deadline: uint,
        challenge-window: uint,
        verification-criteria: (list 5 {
            criterion-description: (string-utf8 100),
            criterion-weight: uint,
            criterion-validated: bool
        })
    }
)

(define-map stake-vault
    { credential-id: uint }
    { locked-stake: uint }
)

(define-map verification-challenges
    { credential-id: uint }
    {
        challenge-evidence: (string-utf8 200),
        challenger-address: principal,
        registrar-verdict: (optional (string-utf8 200))
    }
)

;; Read-only functions
(define-read-only (get-credential-info (credential-id uint))
    (map-get? credential-registry { credential-id: credential-id })
)

(define-read-only (get-locked-stake (credential-id uint))
    (default-to { locked-stake: u0 }
        (map-get? stake-vault { credential-id: credential-id })
    )
)

(define-read-only (get-challenge-info (credential-id uint))
    (map-get? verification-challenges { credential-id: credential-id })
)

;; Private functions
(define-private (verify-credential-stakeholder (credential-id uint))
    (let ((credential-data (unwrap! (get-credential-info credential-id) false)))
        (or
            (is-eq tx-sender protocol-registrar)
            (is-eq tx-sender (get reviewer-address credential-data))
            (is-eq tx-sender (get issuer-address credential-data))
        )
    )
)

(define-private (criterion-validated? (criterion {
    criterion-description: (string-utf8 100),
    criterion-weight: uint,
    criterion-validated: bool
}))
    (get criterion-validated criterion))

(define-private (verify-all-criteria-complete (verification-criteria (list 5 {
        criterion-description: (string-utf8 100),
        criterion-weight: uint,
        criterion-validated: bool
    })))
    (and
        (criterion-validated? (unwrap-panic (element-at verification-criteria u0)))
        (criterion-validated? (unwrap-panic (element-at verification-criteria u1)))
        (criterion-validated? (unwrap-panic (element-at verification-criteria u2)))
        (criterion-validated? (unwrap-panic (element-at verification-criteria u3)))
        (criterion-validated? (unwrap-panic (element-at verification-criteria u4)))
    )
)

(define-private (validate-reviewer-address (reviewer principal))
    (and 
        (not (is-eq reviewer tx-sender))  ;; Reviewer cannot be the issuer
        (not (is-eq reviewer protocol-registrar))  ;; Reviewer cannot be the protocol registrar
        (not (is-eq reviewer (as-contract tx-sender)))  ;; Reviewer cannot be the contract itself
    )
)

(define-private (validate-criterion-weights (criteria (list 5 {
        criterion-description: (string-utf8 100),
        criterion-weight: uint,
        criterion-validated: bool
    })) 
    (total-stake uint))
    (let ((total-criterion-weights (+ 
            (get criterion-weight (unwrap-panic (element-at criteria u0)))
            (get criterion-weight (unwrap-panic (element-at criteria u1)))
            (get criterion-weight (unwrap-panic (element-at criteria u2)))
            (get criterion-weight (unwrap-panic (element-at criteria u3)))
            (get criterion-weight (unwrap-panic (element-at criteria u4)))
        )))
        (and 
            (is-eq total-criterion-weights u100)  ;; Total weights must equal 100%
            (> (len (get criterion-description (unwrap-panic (element-at criteria u0)))) u0)  ;; Validate descriptions
            (> (len (get criterion-description (unwrap-panic (element-at criteria u1)))) u0)
            (> (len (get criterion-description (unwrap-panic (element-at criteria u2)))) u0)
            (> (len (get criterion-description (unwrap-panic (element-at criteria u3)))) u0)
            (> (len (get criterion-description (unwrap-panic (element-at criteria u4)))) u0)
            (> total-stake u0)  ;; Ensure minimum stake exists
        )
    )
)

(define-private (update-criterion-at-index 
    (criterion {
        criterion-description: (string-utf8 100),
        criterion-weight: uint,
        criterion-validated: bool
    })
    (target-index uint)
    (index uint))
    {
        criterion-description: (get criterion-description criterion),
        criterion-weight: (get criterion-weight criterion),
        criterion-validated: (if (is-eq index target-index) 
                               true 
                               (get criterion-validated criterion))
    }
)

;; Public functions
(define-public (submit-credential (credential-id uint) 
                           (reviewer-address principal)
                           (stake-amount uint)
                           (review-duration uint)
                           (verification-criteria (list 5 {
                               criterion-description: (string-utf8 100),
                               criterion-weight: uint,
                               criterion-validated: bool
                           })))
    (let ((current-block block-height))
        (asserts! (is-none (get-credential-info credential-id)) ERROR_CREDENTIAL_ALREADY_EXISTS)
        (asserts! (> stake-amount u0) ERROR_INSUFFICIENT_STAKE)
        (asserts! (> review-duration u0) ERROR_INVALID_INPUT)
        (asserts! (validate-reviewer-address reviewer-address) ERROR_INVALID_REVIEWER_ADDRESS)
        (asserts! (validate-criterion-weights verification-criteria stake-amount) ERROR_INVALID_CRITERIA_DATA)
        
        (map-set credential-registry
            { credential-id: credential-id }
            {
                reviewer-address: reviewer-address,
                issuer-address: tx-sender,
                stake-amount: stake-amount,
                credential-status: credential-status-proposed,
                submission-block: current-block,
                review-deadline: (+ current-block review-duration),
                challenge-window: (+ (+ current-block review-duration) u432), ;; ~3 days after deadline
                verification-criteria: verification-criteria
            }
        )
        
        (map-set stake-vault
            { credential-id: credential-id }
            { locked-stake: u0 }
        )
        
        (ok true)
    )
)

(define-public (deposit-verification-stake (credential-id uint) (stake-deposit uint))
    (let ((credential-data (unwrap! (get-credential-info credential-id) ERROR_CREDENTIAL_NOT_FOUND))
          (current-vault-balance (get locked-stake (get-locked-stake credential-id))))
        
        (asserts! (is-eq tx-sender (get issuer-address credential-data)) ERROR_UNAUTHORIZED_REVIEWER)
        (asserts! (is-eq (get credential-status credential-data) credential-status-proposed) ERROR_INVALID_CREDENTIAL_STATUS)
        (asserts! (> stake-deposit u0) ERROR_INVALID_INPUT)
        
        (try! (stx-transfer? stake-deposit tx-sender (as-contract tx-sender)))
        
        (let ((new-vault-balance (+ current-vault-balance stake-deposit)))
            (map-set stake-vault
                { credential-id: credential-id }
                { locked-stake: new-vault-balance }
            )
            
            (if (>= new-vault-balance (get stake-amount credential-data))
                (map-set credential-registry
                    { credential-id: credential-id }
                    (merge credential-data { credential-status: credential-status-under-review })
                )
                true
            )
            
            (ok true)
        )
    )
)

(define-public (validate-criterion (credential-id uint) (criterion-index uint))
    (let ((credential-data (unwrap! (get-credential-info credential-id) ERROR_CREDENTIAL_NOT_FOUND)))
        (asserts! (is-eq tx-sender (get reviewer-address credential-data)) ERROR_UNAUTHORIZED_REVIEWER)
        (asserts! (is-eq (get credential-status credential-data) credential-status-under-review) ERROR_INVALID_CREDENTIAL_STATUS)
        (asserts! (< criterion-index (len (get verification-criteria credential-data))) ERROR_INVALID_CRITERION_INDEX)
        
        (let ((criteria (get verification-criteria credential-data))
              (updated-verification-criteria 
                (list 
                    (update-criterion-at-index (unwrap-panic (element-at criteria u0)) criterion-index u0)
                    (update-criterion-at-index (unwrap-panic (element-at criteria u1)) criterion-index u1)
                    (update-criterion-at-index (unwrap-panic (element-at criteria u2)) criterion-index u2)
                    (update-criterion-at-index (unwrap-panic (element-at criteria u3)) criterion-index u3)
                    (update-criterion-at-index (unwrap-panic (element-at criteria u4)) criterion-index u4)
                )))
            
            (map-set credential-registry
                { credential-id: credential-id }
                (merge credential-data { verification-criteria: updated-verification-criteria })
            )
            
            (if (verify-all-criteria-complete updated-verification-criteria)
                (map-set credential-registry
                    { credential-id: credential-id }
                    (merge credential-data { 
                        credential-status: credential-status-verified,
                        verification-criteria: updated-verification-criteria 
                    })
                )
                true
            )
            
            (ok true)
        )
    )
)

(define-public (release-reviewer-compensation (credential-id uint))
    (let ((credential-data (unwrap! (get-credential-info credential-id) ERROR_CREDENTIAL_NOT_FOUND))
          (vault-data (get-locked-stake credential-id)))
        
        (asserts! (is-eq tx-sender (get issuer-address credential-data)) ERROR_UNAUTHORIZED_REVIEWER)
        (asserts! (is-eq (get credential-status credential-data) credential-status-verified) ERROR_INVALID_CREDENTIAL_STATUS)
        
        (try! (as-contract (stx-transfer? 
            (get locked-stake vault-data)
            (as-contract tx-sender)
            (get reviewer-address credential-data)
        )))
        
        (map-set stake-vault
            { credential-id: credential-id }
            { locked-stake: u0 }
        )
        
        (ok true)
    )
)

(define-public (challenge-credential-validity (credential-id uint) (challenge-evidence (string-utf8 200)))
    (let ((credential-data (unwrap! (get-credential-info credential-id) ERROR_CREDENTIAL_NOT_FOUND)))
        (asserts! (verify-credential-stakeholder credential-id) ERROR_UNAUTHORIZED_REVIEWER)
        (asserts! (< block-height (get challenge-window credential-data)) ERROR_INVALID_CREDENTIAL_STATUS)
        (asserts! (> (len challenge-evidence) u0) ERROR_INVALID_INPUT)
        
        (map-set verification-challenges
            { credential-id: credential-id }
            {
                challenge-evidence: challenge-evidence,
                challenger-address: tx-sender,
                registrar-verdict: none
            }
        )
        
        (map-set credential-registry
            { credential-id: credential-id }
            (merge credential-data { credential-status: credential-status-contested })
        )
        
        (ok true)
    )
)

(define-public (issue-registrar-verdict (credential-id uint) 
                                  (verdict-details (string-utf8 200))
                                  (issuer-penalty-percentage uint))
    (let ((credential-data (unwrap! (get-credential-info credential-id) ERROR_CREDENTIAL_NOT_FOUND))
          (vault-data (get-locked-stake credential-id)))
        
        (asserts! (is-eq tx-sender protocol-registrar) ERROR_UNAUTHORIZED_REVIEWER)
        (asserts! (is-eq (get credential-status credential-data) credential-status-contested) ERROR_INVALID_CREDENTIAL_STATUS)
        (asserts! (<= issuer-penalty-percentage u100) ERROR_INVALID_INPUT)
        (asserts! (> (len verdict-details) u0) ERROR_INVALID_INPUT)
        
        (let ((penalty-amount (/ (* (get locked-stake vault-data) issuer-penalty-percentage) u100))
              (reviewer-reward-amount (- (get locked-stake vault-data) penalty-amount)))
            
            ;; Process issuer penalty (forfeit to protocol treasury)
            (if (> penalty-amount u0)
                (try! (as-contract (stx-transfer? 
                    penalty-amount
                    (as-contract tx-sender)
                    protocol-registrar
                )))
                true
            )
            
            ;; Process reviewer reward
            (if (> reviewer-reward-amount u0)
                (try! (as-contract (stx-transfer? 
                    reviewer-reward-amount
                    (as-contract tx-sender)
                    (get reviewer-address credential-data)
                )))
                true
            )
            
            ;; Update challenge verdict
            (let ((challenge-data (unwrap! (get-challenge-info credential-id) ERROR_CREDENTIAL_NOT_FOUND)))
                (map-set verification-challenges
                    { credential-id: credential-id }
                    (merge challenge-data { registrar-verdict: (some verdict-details) })
                )
            )
            
            ;; Clear vault and update status
            (map-set stake-vault
                { credential-id: credential-id }
                { locked-stake: u0 }
            )
            
            (map-set credential-registry
                { credential-id: credential-id }
                (merge credential-data { credential-status: credential-status-rejected })
            )
            
            (ok true)
        )
    )
)

(define-public (withdraw-credential-submission (credential-id uint))
    (let ((credential-data (unwrap! (get-credential-info credential-id) ERROR_CREDENTIAL_NOT_FOUND))
          (vault-data (get-locked-stake credential-id)))
        
        (asserts! (verify-credential-stakeholder credential-id) ERROR_UNAUTHORIZED_REVIEWER)
        (asserts! (is-eq (get credential-status credential-data) credential-status-proposed) ERROR_INVALID_CREDENTIAL_STATUS)
        
        ;; Return locked stake to issuer
        (if (> (get locked-stake vault-data) u0)
            (try! (as-contract (stx-transfer? 
                (get locked-stake vault-data)
                (as-contract tx-sender)
                (get issuer-address credential-data)
            )))
            true
        )
        
        (map-set stake-vault
            { credential-id: credential-id }
            { locked-stake: u0 }
        )
        
        (map-set credential-registry
            { credential-id: credential-id }
            (merge credential-data { credential-status: credential-status-rejected })
        )
        
        (ok true)
    )
)
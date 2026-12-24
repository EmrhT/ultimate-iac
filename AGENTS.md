# Detection inventory maintenance

When changing detection enrollment labels, Talon quarantine enrollment, Trivy
scan exclusions or paging filters, audit classification exceptions, or Kyverno
policy exceptions, update `operations/detection-coverage.md` in the same change.
Record scope, effect, and source; avoid including credentials. Verify the
inventory against the modified manifests and identify any relevant live-state
limitations.

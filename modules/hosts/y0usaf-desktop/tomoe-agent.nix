{
  inputPackages,
  ...
}: let
  agent = inputPackages.tomoe-agent.default;
  pulp = inputPackages.tomoe-pulp.default;
in {
  environment.systemPackages = [agent pulp];

  user.ui.tomoe.extraConfig = ''
    (define-extension "tomoe-agent" (:reads ()) (snapshot state event)
      (declare (ignore snapshot event))
      (values state
              (list (service "tomoe-agent" '("${agent}/bin/tomoe-agent" "daemon"))
                    (service "tomoe-pulp" '("${pulp}/bin/tomoe-pulp")))
              nil))
  '';
}

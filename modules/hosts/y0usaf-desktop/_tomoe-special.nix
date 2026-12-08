{
  config,
  flakeInputs,
  lib,
  ...
}: let
  spaces = lib.attrValues config.user.ui.tomoe.botBrowsers;
in {
  options.user.ui.tomoe.botBrowsers = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = {};
    example.cubot = "cubot";
    description = "Bot browsers by bot name, each the special workspace its window rule puts it in. Mod+B then a number shows or hides one: 1 is the first bot by name, 2 the second, up to 9.";
  };

  config.user.ui.tomoe.extraConfig = lib.mkBefore (
    lib.throwIf (builtins.length spaces > 9) "user.ui.tomoe.botBrowsers: Mod+B takes one digit, so at most 9 bot browsers"
    (builtins.readFile "${flakeInputs.tomoe}/examples/special.lisp"
      + ''
        (defparameter +bot-browsers+ '(${lib.concatMapStringsSep " " builtins.toJSON spaces})
          "Special workspaces of the bot browsers, in Mod+B number order.")
        (setf +special-bindings+ (mapcar (lambda (space) (list "b" space :park nil)) +bot-browsers+))

        (define-extension "bot-browsers" (:reads (:command) :state nil) (snapshot state event)
          (declare (ignore snapshot))
          (let ((armed (getf state :armed))
                (name (and (eq (getf event :type) :command) (getf event :name))))
            (cond ((equal name "bot-browsers") (setf armed (not armed)))
                  ((member name '("bot-browsers-cancel" "toggle-special") :test #'equal) (setf armed nil)))
            (values (list :armed armed)
                    (append (list (define-command "bot-browsers"
                                    :description "Arm Mod+B: the next number shows or hides that bot's browser.")
                                  (define-command "bot-browsers-cancel"
                                    :description "Disarm Mod+B without toggling anything.")
                                  (bind-key '(:mod) "b" "bot-browsers" :description "Bot Browsers, then a Number"))
                            (when armed
                              (cons (keyboard-grab :otherwise "bot-browsers-cancel")
                                    (loop for space in +bot-browsers+ for number from 1
                                          collect (bind-key nil (princ-to-string number)
                                                            (invoke "toggle-special" :name space))))))
                    nil)))
      '')
  );
}

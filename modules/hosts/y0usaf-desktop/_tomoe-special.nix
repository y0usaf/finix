{
  config,
  flakeInputs,
  inputPackages,
  lib,
  ...
}: let
  bots = config.user.ui.tomoe.botBrowsers;
in {
  options.user.ui.tomoe.botBrowsers = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = {};
    example.cubot = "cubot";
    description = "Bot browsers by bot name, each the special workspace its window rule puts it in. Mod+B opens a picker of them, numbered by bot name from 1 up to 9; a number or a click shows or hides one.";
  };

  config.user.ui.tomoe.extraConfig = lib.mkBefore (
    lib.throwIf (builtins.length (builtins.attrNames bots) > 9) "user.ui.tomoe.botBrowsers: the Mod+B picker takes one digit, so at most 9 bot browsers"
    (builtins.readFile "${flakeInputs.tomoe}/examples/special.lisp"
      + ''
        (defparameter +bot-browsers+ '(${lib.concatStringsSep " " (lib.mapAttrsToList (bot: space: "(${builtins.toJSON bot} ${builtins.toJSON space})") bots)})
          "(BOT SPACE) of each bot browser, in Mod+B number order.")
        (setf +special-bindings+ (mapcar (lambda (bot) (list "b" (second bot) :park nil)) +bot-browsers+))

        (defun bot-browsers--state (snapshot space)
          (let ((ids (loop for entry in (context snapshot :rules)
                           when (equal space (cdr (assoc :special (getf entry :properties))))
                             collect (getf entry :id))))
            (cond ((null ids) "not running")
                  ((find-if (lambda (place) (and (member (getf place :id) ids) (getf place :visible)))
                            (context snapshot :layout))
                   "shown")
                  (t "hidden"))))

        (define-extension "bot-browsers" (:reads (:command :ui :rules :layout) :state nil) (snapshot state event)
          (let ((open (getf state :open))
                (selected (getf state :selected 0))
                (name (and (eq (getf event :type) :command) (getf event :name)))
                (own (equal (getf event :owner) "bot-browsers"))
                (toggle nil))
            (cond ((equal name "toggle-special") (setf open nil))
                  ((and own (equal name "bot-browsers")) (setf open (not open) selected 0))
                  ((and own open)
                   (multiple-value-bind (action index) (menu-choice event selected (length +bot-browsers+))
                     (case action
                       (:select (setf toggle (second (nth index +bot-browsers+)) open nil))
                       (:cancel (setf open nil))
                       (:move (setf selected index))))))
            (values (list :open open :selected selected)
                    (append (list (define-command "bot-browsers" :description "Open or close the bot browser picker.")
                                  (bind-key '(:mod) "b" "bot-browsers" :description "Bot Browsers"))
                            (when open
                              (append (menu-dialog :bot-browsers
                                                   (loop for (bot space) in +bot-browsers+ for number from 1
                                                         collect (format nil "~D   ~A   ~A" number bot
                                                                         (bot-browsers--state snapshot space)))
                                                   selected :title "Bot browsers")
                                      (loop for (nil space) in +bot-browsers+ for number from 1
                                            collect (bind-key nil (princ-to-string number)
                                                              (invoke "toggle-special" :name space))))))
                    (when toggle
                      (list (launch "${inputPackages.tomoe.default}/bin/tomoe" "command" "toggle-special"
                                    (format nil "name=~A" toggle)))))))
      '')
  );
}

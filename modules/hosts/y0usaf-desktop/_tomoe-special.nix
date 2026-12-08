{
  flakeInputs,
  lib,
  ...
}: {
  user.ui.tomoe.extraConfig = lib.mkBefore (
    builtins.readFile "${flakeInputs.tomoe}/examples/special.lisp"
    + ''
      (setf +special-bindings+ nil)
    ''
  );
}

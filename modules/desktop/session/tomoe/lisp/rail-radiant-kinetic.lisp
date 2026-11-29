(in-package #:tomoe-user)

(defparameter +rk--palettes+
  (list
   :dark (list
          :ink "#060912FF"
          :shadow "#04070FFF"
          :shadow-soft "#04070FE8"
          :spec "#F2FCFFEE"
          :spec-soft "#C8F3FFCC"
          :deep-inset "#081226CC"
          :cobalt-inset "#0A2A6ECC"
          :cyan-hi "#B8F8FFFF"
          :cyan-mid "#22B8FFFF"
          :cobalt-lo "#1352C4FF"
          :spine-hi "#364F7AFF"
          :spine-mid "#1D2C4AFF"
          :spine-lo "#0F182CFF"
          :strut-hi "#2D4670FF"
          :strut-lo "#121D36FF"
          :clock-bg "#9AF4FFFF"
          :clock-fg "#060912FF"
          :cell-bg "#111B30FF"
          :well "#070C18FF"
          :label "#6CE8FFFF"
          :value "#F4FAFFFF"
          :stamp-bg "#EBF4FFFF"
          :stamp-fg "#060912FF"
          :stamp-sub "#0E44A8FF"
          :bar-cpu-hi "#A8F7FFFF" :bar-cpu-lo "#1EAFFFFF"
          :bar-mem-hi "#A8D4FFFF" :bar-mem-lo "#2E7CF6FF"
          :bar-gpu-hi "#B4F8FFFF" :bar-gpu-lo "#00C8F0FF"
          :bar-vrm-hi "#B8FFF4FF" :bar-vrm-lo "#14BFA8FF"
          :voice-hi "#FFA8C8FF" :voice-mid "#F23874FF" :voice-lo "#9E1448FF")
   :light (list
           :ink "#060912FF"
           :shadow "#04070FFF"
           :shadow-soft "#04070FE0"
           :spec "#FFFFFFFF"
           :spec-soft "#FFFFFFD8"
           :deep-inset "#1C356666"
           :cobalt-inset "#0A2A6EC8"
           :cyan-hi "#B0F7FFFF"
           :cyan-mid "#1DB2FFFF"
           :cobalt-lo "#124EC2FF"
           :spine-hi "#FFFFFFFF"
           :spine-mid "#DCE9F8FF"
           :spine-lo "#9EBBE0FF"
           :strut-hi "#EDF5FFFF"
           :strut-lo "#9BB8DEFF"
           :clock-bg "#90EFFFFF"
           :clock-fg "#060912FF"
           :cell-bg "#F2F7FFFF"
           :well "#0A1324FF"
           :label "#0D47A1FF"
           :value "#060912FF"
           :stamp-bg "#111E3BFF"
           :stamp-fg "#F5FAFFFF"
           :stamp-sub "#7CEBFFFF"
           :bar-cpu-hi "#A8F7FFFF" :bar-cpu-lo "#18A4F5FF"
           :bar-mem-hi "#9EC8FFFF" :bar-mem-lo "#2670E8FF"
           :bar-gpu-hi "#B0F6FFFF" :bar-gpu-lo "#00B6E0FF"
           :bar-vrm-hi "#AEFFF2FF" :bar-vrm-lo "#0FA892FF"
           :voice-hi "#FFA8C8FF" :voice-mid "#E82866FF" :voice-lo "#961042FF")))

(defun rk--store (state)
  (or (getf (getf state :rail-memo) :rk-box)
      (setf (getf (getf state :rail-memo) :rk-box)
            (list :theme-mode nil :theme-prev nil :theme-wipe-at nil
                  :focus-id nil :prev-id nil :curr-side nil :prev-side nil
                  :focus-rect nil :v-old-cy 0.0d0 :v-new-cy 0.0d0 :v-dir 1.0d0 :h-dir 1.0d0
                  :switch-at nil :switch-flow nil :switch-dur 0.36d0 :switch-kind :horizontal
                  :arrow-from (coerce pi 'double-float) :arrow-to (coerce pi 'double-float)
                  :arrow-rot-at nil :arrow-rot-dur 0.32d0
                  :win-rects nil :layout-move-at nil
                  :voice-active nil :voice-since nil :voice-fade nil :voice-sample-at nil
                  :voice-level 0.0d0 :voice-peak 0.0d0 :voice-hist nil :voice-len 0))))

(defun rk--mode (snapshot)
  (or (state-value snapshot :theme-mode) :dark))

(defun rk--pal (mode)
  (getf +rk--palettes+ mode (getf +rk--palettes+ :dark)))

(defun rk--c (pal key)
  (getf pal key))

(defun rk--cel2 (angle c1 c2 split)
  (list :linear angle
        (list 0.0d0 c1) (list split c1)
        (list split c2) (list 1.0d0 c2)))

(defun rk--cel3 (angle c1 c2 c3 s1 s2)
  (list :linear angle
        (list 0.0d0 c1) (list s1 c1)
        (list s1 c2) (list s2 c2)
        (list s2 c3) (list 1.0d0 c3)))

(defun rk--radial3 (cx cy rx ry c1 c2 c3 s1 s2)
  (list :radial cx cy rx ry
        (list 0.0d0 c1) (list s1 c1)
        (list s1 c2) (list s2 c2)
        (list s2 c3) (list 1.0d0 c3)))

(defun rk--text (text color size &optional (font "IBM Plex Mono"))
  (ui :text :text text :color color :size size :line-height (round (* size 1.15d0)) :font font))

(defun rk--digits (mib)
  (if (realp mib)
      (let ((gib (/ (coerce mib 'double-float) 1024.0d0)))
        (if (>= gib 10.0d0)
            (format nil "~DG" (round gib))
            (format nil "~,1FG" gib)))
      "--G"))

(defun rk--readings (state)
  (let* ((meter (getf state :rail-meter))
         (cpu-raw (getf state :cpu))
         (mem-raw (getf state :memory))
         (gpu-raw (getf state :gpu))
         (has-gpu (and (getf gpu-raw :percent) (< (or (getf gpu-raw :failures) 0) 3)))
         (cpu-pct (max 0.0d0 (min 100.0d0 (coerce (or (getf meter :cpu) (getf cpu-raw :percent) 0) 'double-float))))
         (mem-pct (max 0.0d0 (min 100.0d0 (coerce (or (getf meter :memory) (getf mem-raw :percent) 0) 'double-float))))
         (gpu-pct (when has-gpu
                    (max 0.0d0 (min 100.0d0 (coerce (or (getf meter :gpu) (getf gpu-raw :percent) 0) 'double-float)))))
         (vram-total (or (getf gpu-raw :total) 0))
         (vram-used (or (getf meter :vram-used) (getf gpu-raw :used) 0))
         (vram-pct (when has-gpu
                     (max 0.0d0 (min 100.0d0
                                     (coerce (or (getf meter :vram)
                                                 (if (plusp vram-total)
                                                     (/ (* 100.0d0 vram-used) vram-total)
                                                     0.0d0))
                                             'double-float))))))
    (list
     (list :label "CPU" :percent cpu-pct :value (format nil "~D%" (round cpu-pct)))
     (list :label "MEM" :percent mem-pct :value (format nil "~D%" (round mem-pct)))
     (when has-gpu
       (list :label "GPU" :percent gpu-pct :value (format nil "~D%" (round gpu-pct))))
     (when has-gpu
       (list :label "VRM" :percent vram-pct :value (rk--digits vram-used))))))

(defun rk--on-output-p (output box)
  (let ((ox (getf output :x))
        (oy (getf output :y))
        (ow (getf output :width))
        (oh (getf output :height))
        (wx (getf box :x))
        (wy (getf box :y))
        (ww (getf box :width))
        (wh (getf box :height)))
    (and (< wx (+ ox ow))
         (> (+ wx ww) ox)
         (< wy (+ oy oh))
         (> (+ wy wh) oy))))

(defun rk--box-rect (box)
  (when (and box (realp (getf box :x)) (realp (getf box :y))
             (realp (getf box :width)) (realp (getf box :height)))
    (let ((x (coerce (getf box :x) 'double-float))
          (y (coerce (getf box :y) 'double-float))
          (w (coerce (getf box :width) 'double-float))
          (h (coerce (getf box :height) 'double-float)))
      (list x y (+ x w) (+ y h)))))

(defun rk--side-sign (side)
  (case side (:left -1.0d0) (:right 1.0d0) (t 0.0d0)))

(defun rk--side-angle (side)
  (case side (:right 0.0d0) (t (coerce pi 'double-float))))

(defun rk--ease-kinetic (u)
  (let* ((c (max 0.0d0 (min 1.0d0 u)))
         (inv (- 1.0d0 c))
         (base (- 1.0d0 (* inv inv inv)))
         (over (* 0.07d0 (sin (* c (coerce pi 'double-float))) inv)))
    (max 0.0d0 (min 1.08d0 (+ base over)))))

(defun rk--current-arrow-angle (rk now)
  (let ((rot-at (getf rk :arrow-rot-at))
        (rot-dur (max 0.05d0 (or (getf rk :arrow-rot-dur) 0.32d0)))
        (from (or (getf rk :arrow-from) (coerce pi 'double-float)))
        (to (or (getf rk :arrow-to) (coerce pi 'double-float))))
    (if (and rot-at (< (- now rot-at) rot-dur))
        (let ((e (rk--ease-kinetic (/ (- now rot-at) rot-dur))))
          (+ from (* (- to from) e)))
        to)))

(defun rk--start-arrow-angle (rk dst-ang now rapid)
  (let* ((cur-ang (rk--current-arrow-angle rk now))
         (two-pi (* 2.0d0 (coerce pi 'double-float)))
         (raw-diff (mod (- dst-ang cur-ang) two-pi))
         (delta (if (> raw-diff (coerce pi 'double-float))
                    (- raw-diff two-pi)
                    raw-diff))
         (target (+ cur-ang delta)))
    (setf (getf rk :arrow-from) cur-ang
          (getf rk :arrow-to) target
          (getf rk :arrow-rot-at) now
          (getf rk :arrow-rot-dur) (if rapid 0.20d0 0.32d0))))

(defun rk--update-theme (rk mode now)
  (let ((cur (getf rk :theme-mode)))
    (cond
      ((null cur)
       (setf (getf rk :theme-mode) mode
             (getf rk :theme-prev) mode
             (getf rk :theme-wipe-at) nil))
      ((not (eq mode cur))
       (setf (getf rk :theme-prev) cur
             (getf rk :theme-mode) mode
             (getf rk :theme-wipe-at) now)))))

(defun rk--update-layout-motion (rk snapshot output carried now)
  (let* ((cur (loop for entry in carried
                    for id = (getf entry :id)
                    for box = (rail--layout-entry snapshot id)
                    when (and box (getf box :visible) (rk--on-output-p output box))
                    collect (list id (getf box :x) (getf box :y) (getf box :width) (getf box :height))))
         (prev (getf rk :win-rects)))
    (when (and prev (not (equal cur prev)))
      (setf (getf rk :layout-move-at) now))
    (setf (getf rk :win-rects) cur)))

(defun rk--column-dir (snapshot side old-id new-id)
  (let* ((cols (state-value snapshot :deck-columns))
         (col (and cols side (getf cols side)))
         (p-old (and col (position old-id col)))
         (p-new (and col (position new-id col))))
    (when (and p-old p-new (/= p-old p-new))
      (if (> p-new p-old) 1.0d0 -1.0d0))))

(defun rk--update-focus (rk snapshot key-id side seam now)
  (let* ((cur (getf rk :focus-id))
         (new-box (and key-id (rail--layout-entry snapshot key-id)))
         (new-rect (rk--box-rect new-box)))
    (cond
      ((and key-id (null cur))
       (let ((ang (if seam (rk--side-angle side) 0.0d0)))
         (setf (getf rk :focus-id) key-id
               (getf rk :prev-id) nil
               (getf rk :curr-side) side
               (getf rk :prev-side) side
               (getf rk :focus-rect) new-rect
               (getf rk :arrow-from) ang
               (getf rk :arrow-to) ang
               (getf rk :arrow-rot-at) nil)))
      ((and key-id (not (eql key-id cur)))
       (let* ((last-at (getf rk :switch-at))
              (gap (if last-at (- now last-at) 999.0d0))
              (rapid (< gap 0.55d0))
              (prev-side (getf rk :curr-side))
              (old-box (rail--layout-entry snapshot cur))
              (old-rect-now (rk--box-rect old-box))
              (saved-old-rect (getf rk :focus-rect))
              (ref-old-rect (or old-rect-now saved-old-rect))
              (new-cx (if new-rect (* 0.5d0 (+ (first new-rect) (third new-rect))) 0.0d0))
              (new-cy (if new-rect (* 0.5d0 (+ (second new-rect) (fourth new-rect))) 0.0d0))
              (old-cx (when ref-old-rect (* 0.5d0 (+ (first ref-old-rect) (third ref-old-rect)))))
              (old-cy (when ref-old-rect (* 0.5d0 (+ (second ref-old-rect) (fourth ref-old-rect)))))
              (dx (if (and old-cx new-rect) (- new-cx old-cx) 0.0d0))
              (dy (if (and old-cy new-rect) (- new-cy old-cy) 0.0d0))
              (side-flip (and seam prev-side side (not (eq prev-side side))))
              (is-horiz (cond
                          (side-flip t)
                          ((and ref-old-rect new-rect (> (max (abs dx) (abs dy)) 4.0d0))
                           (> (abs dx) (abs dy)))
                          (t nil)))
              (h-dir (cond
                       ((> (abs dx) 4.0d0) (if (> dx 0.0d0) 1.0d0 -1.0d0))
                       (side (if (eq side :right) 1.0d0 -1.0d0))
                       (t 1.0d0)))
              (v-dir (cond
                       ((> (abs dy) 4.0d0) (if (> dy 0.0d0) 1.0d0 -1.0d0))
                       (t (or (rk--column-dir snapshot side cur key-id) 1.0d0))))
              (v-old-cy (cond
                          ((and old-cy new-rect (> (abs dy) 4.0d0))
                           (max (- (second new-rect) 24.0d0)
                                (min (+ (fourth new-rect) 24.0d0) old-cy)))
                          (new-rect
                           (if (> v-dir 0.0d0) (- (second new-rect) 16.0d0) (+ (fourth new-rect) 16.0d0)))
                          (t 0.0d0)))
              (dst-ang (if seam
                           (rk--side-angle side)
                           (if is-horiz
                               (if (> h-dir 0.0d0) 0.0d0 (coerce pi 'double-float))
                               (if (> v-dir 0.0d0)
                                   (* 0.5d0 (coerce pi 'double-float))
                                   (* -0.5d0 (coerce pi 'double-float)))))))
         (setf (getf rk :prev-id) cur
               (getf rk :focus-id) key-id
               (getf rk :prev-side) prev-side
               (getf rk :curr-side) side
               (getf rk :focus-rect) (or new-rect (getf rk :focus-rect))
               (getf rk :switch-at) now
               (getf rk :switch-flow) (if rapid :pour :siphon)
               (getf rk :h-dir) h-dir
               (getf rk :v-dir) v-dir
               (getf rk :v-old-cy) v-old-cy
               (getf rk :v-new-cy) new-cy)
         (if is-horiz
             (progn
               (setf (getf rk :switch-kind) :horizontal
                     (getf rk :switch-dur) (if rapid 0.18d0 0.36d0))
               (rk--start-arrow-angle rk dst-ang now rapid))
             (progn
               (setf (getf rk :switch-kind) :vertical
                     (getf rk :switch-dur) (if rapid 0.18d0 0.30d0))
               (if seam
                   (when (and side (null prev-side))
                     (let ((ang (rk--side-angle side)))
                       (setf (getf rk :arrow-from) ang
                             (getf rk :arrow-to) ang
                             (getf rk :arrow-rot-at) nil)))
                   (rk--start-arrow-angle rk dst-ang now rapid))))))
      ((and key-id side (not (eq side (getf rk :curr-side))))
       (let* ((last-at (getf rk :switch-at))
              (gap (if last-at (- now last-at) 999.0d0))
              (rapid (< gap 0.55d0))
              (prev-side (getf rk :curr-side)))
         (setf (getf rk :prev-side) prev-side
               (getf rk :curr-side) side
               (getf rk :focus-rect) (or new-rect (getf rk :focus-rect)))
         (when (and seam prev-side)
           (setf (getf rk :switch-at) now
                 (getf rk :switch-kind) :horizontal
                 (getf rk :h-dir) (if (eq side :right) 1.0d0 -1.0d0)
                 (getf rk :switch-flow) (if rapid :pour :siphon)
                 (getf rk :switch-dur) (if rapid 0.18d0 0.32d0))
           (rk--start-arrow-angle rk (rk--side-angle side) now rapid))))
      (new-rect
       (setf (getf rk :focus-rect) new-rect)))))

(defun rk--update-voice (rk voice levels now)
  (let* ((cur (if (and levels (realp (first levels)))
                  (max 0.0d0 (min 1.0d0 (coerce (first levels) 'double-float)))
                  0.0d0))
         (hist (loop for i below 16
                     for v = (nth i levels)
                     collect (if (realp v)
                                 (max 0.0d0 (min 1.0d0 (coerce v 'double-float)))
                                 0.0d0)))
         (peak (loop for x in (subseq hist 0 8) maximize x))
         (len (length levels)))
    (cond
      (voice
       (let ((was-active (getf rk :voice-active))
             (changed (or (not (eql len (getf rk :voice-len)))
                          (not (equal hist (getf rk :voice-hist))))))
         (unless was-active
           (setf (getf rk :voice-since) now
                 (getf rk :voice-fade) nil
                 (getf rk :voice-sample-at) now))
         (when changed
           (setf (getf rk :voice-sample-at) now))
         (setf (getf rk :voice-active) t
               (getf rk :voice-level) cur
               (getf rk :voice-peak) peak
               (getf rk :voice-hist) hist
               (getf rk :voice-len) len)))
      ((getf rk :voice-active)
       (setf (getf rk :voice-active) nil
             (getf rk :voice-fade) now))
      ((and (getf rk :voice-fade) (>= (- now (getf rk :voice-fade)) 0.52d0))
       (setf (getf rk :voice-fade) nil
             (getf rk :voice-sample-at) nil
             (getf rk :voice-level) 0.0d0
             (getf rk :voice-peak) 0.0d0
             (getf rk :voice-hist) nil
             (getf rk :voice-len) 0)))))

(defun rk--clock-module (pal)
  (let ((hh (clock-text "%H"))
        (mm (clock-text "%M"))
        (ink (rk--c pal :ink))
        (fg (rk--c pal :clock-fg)))
    (ui :column :width 38 :height 54 :radius 5
        :border 1.5d0 :border-color ink
        :background (rk--c pal :clock-bg)
        :shadow (list (list 1 2 0 0 (rk--c pal :shadow)))
        :align :center :justify :center :gap 2
        :children (list (rk--text hh fg 14 "IBM Plex Mono")
                        (ui :rect :width 20 :height 2 :background ink)
                        (rk--text mm fg 14 "IBM Plex Mono")))))

(defun rk--gauge-module (pal label value percent hi lo)
  (let* ((ink (rk--c pal :ink))
         (pct (max 0.0d0 (min 100.0d0 (coerce (or percent 0) 'double-float))))
         (bar-w (max 2 (round (* 24.0d0 (/ pct 100.0d0))))))
    (ui :column :width 38 :height 50 :radius 5
        :border 1.5d0 :border-color ink
        :background (rk--c pal :cell-bg)
        :shadow (list (list 1 2 0 0 (rk--c pal :shadow)))
        :align :center :justify :center :gap 2
        :children (list
                   (rk--text label (rk--c pal :label) 11 "IBM Plex Mono")
                   (rk--text value (rk--c pal :value) 11 "IBM Plex Mono")
                   (ui :row :width 30 :height 7 :radius 2
                       :border 1.5d0 :border-color ink
                       :background (rk--c pal :well)
                       :align :center :justify :start :padding (list 0 0 0 1)
                       :children (list
                                  (ui :rect :width bar-w :height 4 :radius 1
                                      :background (rk--cel2 180 hi lo 0.45d0))))))))

(defun rk--core-module (pal)
  (let ((ink (rk--c pal :ink)))
    (ui :column :width 38 :height 42 :radius 8
        :border 2 :border-color ink
        :background (rk--radial3 0.34d0 0.28d0 0.80d0 0.80d0
                                 (rk--c pal :spec)
                                 (rk--c pal :cyan-mid)
                                 (rk--c pal :cobalt-lo)
                                 0.28d0 0.66d0)
        :shadow (list (list 1 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :cobalt-inset) :inset))
        :align :center :justify :center)))

(defun rk--date-module (pal)
  (let ((day (string-upcase (clock-text "%a")))
        (num (clock-text "%d"))
        (mon (string-upcase (clock-text "%b")))
        (ink (rk--c pal :ink)))
    (ui :column :width 38 :height 54 :radius 5
        :border 1.5d0 :border-color ink
        :background (rk--c pal :stamp-bg)
        :shadow (list (list 1 2 0 0 (rk--c pal :shadow)))
        :align :center :justify :center :gap 1
        :children (list (rk--text day (rk--c pal :stamp-sub) 11 "IBM Plex Mono")
                        (rk--text num (rk--c pal :stamp-fg) 14 "IBM Plex Mono")
                        (rk--text mon (rk--c pal :stamp-sub) 11 "IBM Plex Mono")))))

(defun rk--spine-metrics (state seam)
  (let* ((readings (rk--readings state))
         (r-cpu (nth 0 readings))
         (r-mem (nth 1 readings))
         (r-gpu (nth 2 readings))
         (r-vrm (nth 3 readings))
         (above (+ 6 54 5 (if r-cpu 55 0) (if r-mem 55 0)))
         (below (+ (if r-gpu 55 0) (if r-vrm 55 0) 5 54 6))
         (total-h (+ above 42 below))
         (cx (+ (getf seam :x) (floor (getf seam :width) 2)))
         (cy (+ (getf seam :y) (floor (getf seam :height) 2)))
         (top-y (- cy (floor total-h 2)))
         (core-y (+ top-y above 21)))
    (list :cx cx :cy cy :w 44 :h total-h
          :x0 (- cx 22) :y0 top-y :x1 (+ cx 22) :y1 (+ top-y total-h)
          :core-y core-y :readings readings)))

(defun rk--spine-surface (pal context metrics)
  (let* ((output (getf context :output))
         (ink (rk--c pal :ink))
         (sh (rk--c pal :shadow))
         (out-h (getf output :height))
         (out-y (getf output :y))
         (cx (getf metrics :cx))
         (spine-w (getf metrics :w))
         (spine-h (getf metrics :h))
         (top-pad (max 0 (- (getf metrics :y0) out-y)))
         (surf-w 50)
         (surf-x (- cx 25))
         (spine-x (floor (- surf-w spine-w) 2))
         (readings (getf metrics :readings))
         (r-cpu (nth 0 readings))
         (r-mem (nth 1 readings))
         (r-gpu (nth 2 readings))
         (r-vrm (nth 3 readings))
         (modules
           (remove nil
                   (list
                    (rk--clock-module pal)
                    (when r-cpu
                      (rk--gauge-module pal "CPU" (getf r-cpu :value) (getf r-cpu :percent)
                                        (rk--c pal :bar-cpu-hi) (rk--c pal :bar-cpu-lo)))
                    (when r-mem
                      (rk--gauge-module pal "MEM" (getf r-mem :value) (getf r-mem :percent)
                                        (rk--c pal :bar-mem-hi) (rk--c pal :bar-mem-lo)))
                    (rk--core-module pal)
                    (when r-gpu
                      (rk--gauge-module pal "GPU" (getf r-gpu :value) (getf r-gpu :percent)
                                        (rk--c pal :bar-gpu-hi) (rk--c pal :bar-gpu-lo)))
                    (when r-vrm
                      (rk--gauge-module pal "VRM" (getf r-vrm :value) (getf r-vrm :percent)
                                        (rk--c pal :bar-vrm-hi) (rk--c pal :bar-vrm-lo)))
                    (rk--date-module pal))))
         (strut-layer
           (ui :column :width surf-w :height out-h :align :center :justify :center :gap 0
               :children (list
                          (ui :rect :width 22 :height 8 :radius 3
                              :border 2 :border-color ink
                              :background (rk--cel2 180 (rk--c pal :cyan-hi) (rk--c pal :cyan-mid) 0.45d0)
                              :shadow (list (list 2 2 0 0 sh)
                                            (list 0 2 0 0 (rk--c pal :spec) :inset)))
                          (ui :rect :width 10 :height (max 100 (- out-h 120)) :radius 0
                              :border 2 :border-color ink
                              :background (rk--cel2 90 (rk--c pal :strut-hi) (rk--c pal :strut-lo) 0.45d0)
                              :shadow (list (list 2 0 0 0 sh)
                                            (list 2 0 0 0 (rk--c pal :spec-soft) :inset)))
                          (ui :rect :width 22 :height 8 :radius 3
                              :border 2 :border-color ink
                              :background (rk--cel2 180 (rk--c pal :cyan-hi) (rk--c pal :cyan-mid) 0.45d0)
                              :shadow (list (list 2 2 0 0 sh)
                                            (list 0 2 0 0 (rk--c pal :spec) :inset))))))
         (spine-layer
           (ui :column :width surf-w :height out-h :align :start :justify :start
               :children (list
                          (ui :rect :width surf-w :height top-pad)
                          (ui :row :width surf-w :height spine-h :align :center :justify :start
                              :children (list
                                         (ui :rect :width spine-x)
                                         (ui :column :width spine-w :height spine-h :radius 8
                                             :border 2 :border-color ink
                                             :background (rk--cel3 98
                                                                   (rk--c pal :spine-hi)
                                                                   (rk--c pal :spine-mid)
                                                                   (rk--c pal :spine-lo)
                                                                   0.26d0 0.74d0)
                                             :shadow (list (list 2 3 0 0 sh)
                                                           (list 2 2 0 0 (rk--c pal :spec-soft) :inset)
                                                           (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
                                             :align :center :justify :center
                                             :padding (list 6 0 6 0) :gap 5
                                             :children modules)))))))
    (shell-surface
     :radiant-kinetic-spine
     (ui :stack :width surf-w :height out-h
         :children (list strut-layer spine-layer))
     :output (getf output :name) :anchors '(:top :left)
     :margin (list 0 0 0 (- surf-x (getf output :x)))
     :width surf-w :height out-h
     :layer (or (getf context :layer) :top) :background "#00000000" :click-through t)))

(defun rk--bar-clock-chip (pal)
  (let ((ink (rk--c pal :ink))
        (fg (rk--c pal :clock-fg))
        (hm (clock-text "%H:%M")))
    (ui :row :width 78 :height 34 :radius 6
        :border 2 :border-color ink
        :background (rk--c pal :clock-bg)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow)))
        :align :center :justify :center
        :children (list (rk--text hm fg 15 "IBM Plex Mono")))))

(defun rk--bar-date-chip (pal)
  (let ((ink (rk--c pal :ink))
        (day (string-upcase (clock-text "%a")))
        (rest-str (string-upcase (clock-text "%d %b"))))
    (ui :row :width 136 :height 34 :radius 6
        :border 2 :border-color ink
        :background (rk--c pal :stamp-bg)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow)))
        :align :center :justify :center :gap 6
        :children (list (rk--text day (rk--c pal :stamp-sub) 12 "IBM Plex Mono")
                        (rk--text rest-str (rk--c pal :stamp-fg) 13 "IBM Plex Mono")))))

(defun rk--bar-gauge-chip (pal label value percent hi lo)
  (let* ((ink (rk--c pal :ink))
         (pct (max 0.0d0 (min 100.0d0 (coerce (or percent 0) 'double-float))))
         (bar-w (max 3 (round (* 28.0d0 (/ pct 100.0d0))))))
    (ui :row :width 144 :height 34 :radius 6
        :border 2 :border-color ink
        :background (rk--c pal :cell-bg)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow)))
        :align :center :justify :center :gap 6
        :children (list
                   (rk--text label (rk--c pal :label) 11 "IBM Plex Mono")
                   (rk--text value (rk--c pal :value) 13 "IBM Plex Mono")
                   (ui :row :width 34 :height 9 :radius 2
                       :border 1.5d0 :border-color ink
                       :background (rk--c pal :well)
                       :align :center :justify :start :padding (list 0 0 0 1)
                       :children (list
                                  (ui :rect :width bar-w :height 5 :radius 1
                                      :background (rk--cel2 180 hi lo 0.45d0))))))))

(defun rk--bar-core-chip (pal voice-hot)
  (let ((ink (rk--c pal :ink))
        (hi (if voice-hot (rk--c pal :voice-hi) (rk--c pal :spec)))
        (mid (if voice-hot (rk--c pal :voice-mid) (rk--c pal :cyan-mid)))
        (lo (if voice-hot (rk--c pal :voice-lo) (rk--c pal :cobalt-lo))))
    (ui :row :width 34 :height 34 :radius 8
        :border 2 :border-color ink
        :background (rk--radial3 0.34d0 0.28d0 0.80d0 0.80d0 hi mid lo 0.28d0 0.66d0)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :cobalt-inset) :inset))
        :align :center :justify :center)))

(defun rk--bar-metrics (state strips has-top)
  (let* ((readings (rk--readings state))
         (r-cpu (nth 0 readings))
         (r-mem (nth 1 readings))
         (r-gpu (nth 2 readings))
         (r-vrm (nth 3 readings))
         (top-box nil)
         (bot-box nil)
         (core-x 0.0d0)
         (core-y 0.0d0)
         (has-core nil))
    (dolist (strip strips)
      (when (eq (getf strip :axis) :x)
        (let* ((place (getf strip :place))
               (sx (coerce (getf strip :x) 'double-float))
               (sy (coerce (getf strip :y) 'double-float))
               (sw (coerce (getf strip :width) 'double-float))
               (sh (coerce (getf strip :height) 'double-float))
               (cap-h 44.0d0)
               (pad-x 8.0d0)
               (gap 6.0d0))
          (if (eq place :top)
              (let* ((cap-w (+ (* 2.0d0 pad-x) 78.0d0 gap 136.0d0))
                     (bx0 (+ sx (* 0.5d0 (- sw cap-w))))
                     (by1 (- (+ sy sh) 1.0d0))
                     (by0 (- by1 cap-h)))
                (setf top-box (list bx0 by0 (+ bx0 cap-w) by1)))
              (let* ((items (remove nil
                                    (list (unless has-top (cons :clock 78.0d0))
                                          (when r-cpu (cons :cpu 144.0d0))
                                          (when r-mem (cons :mem 144.0d0))
                                          (cons :core 34.0d0)
                                          (when r-gpu (cons :gpu 144.0d0))
                                          (when r-vrm (cons :vrm 144.0d0))
                                          (unless has-top (cons :date 136.0d0)))))
                     (sum-w (loop for it in items sum (cdr it)))
                     (cap-w (+ (* 2.0d0 pad-x) sum-w (* gap (max 0 (1- (length items))))))
                     (bx0 (+ sx (* 0.5d0 (- sw cap-w))))
                     (by0 (+ sy 1.0d0))
                     (by1 (+ by0 cap-h))
                     (cursor (+ bx0 pad-x)))
                (setf bot-box (list bx0 by0 (+ bx0 cap-w) by1))
                (dolist (it items)
                  (when (eq (car it) :core)
                    (setf has-core t
                          core-x (+ cursor (* 0.5d0 (cdr it)))
                          core-y (+ by0 (* 0.5d0 cap-h))))
                  (incf cursor (+ (cdr it) gap))))))))
    (list :top-box top-box :bot-box bot-box
          :has-core has-core :core-x core-x :core-y core-y)))

(defun rk--bar-surface (pal context rk strip has-top)
  (let* ((output (getf context :output))
         (state (getf context :state))
         (place (getf strip :place))
         (horiz (eq (getf strip :axis) :x))
         (ink (rk--c pal :ink))
         (sh (rk--c pal :shadow))
         (readings (rk--readings state))
         (r-cpu (nth 0 readings))
         (r-mem (nth 1 readings))
         (r-gpu (nth 2 readings))
         (r-vrm (nth 3 readings))
         (voice-hot (and (getf rk :voice-active)
                         (> (or (getf rk :voice-level) 0.0d0) 0.02d0)))
         (tag (string-upcase (symbol-name place)))
         (w (rail--design (getf strip :width)))
         (h (rail--design (getf strip :height)))
         (body
           (if horiz
               (let* ((chips
                        (if (eq place :top)
                            (list (rk--bar-clock-chip pal)
                                  (rk--bar-date-chip pal))
                            (remove nil
                                    (list
                                     (unless has-top (rk--bar-clock-chip pal))
                                     (when r-cpu
                                       (rk--bar-gauge-chip pal "CPU" (getf r-cpu :value) (getf r-cpu :percent)
                                                           (rk--c pal :bar-cpu-hi) (rk--c pal :bar-cpu-lo)))
                                     (when r-mem
                                       (rk--bar-gauge-chip pal "MEM" (getf r-mem :value) (getf r-mem :percent)
                                                           (rk--c pal :bar-mem-hi) (rk--c pal :bar-mem-lo)))
                                     (rk--bar-core-chip pal voice-hot)
                                     (when r-gpu
                                       (rk--bar-gauge-chip pal "GPU" (getf r-gpu :value) (getf r-gpu :percent)
                                                           (rk--c pal :bar-gpu-hi) (rk--c pal :bar-gpu-lo)))
                                     (when r-vrm
                                       (rk--bar-gauge-chip pal "VRM" (getf r-vrm :value) (getf r-vrm :percent)
                                                           (rk--c pal :bar-vrm-hi) (rk--c pal :bar-vrm-lo)))
                                     (unless has-top (rk--bar-date-chip pal))))))
                      (cap-w (if (eq place :top)
                                 (+ 16 78 6 136)
                                 (+ 16
                                    (if has-top 0 78)
                                    (if r-cpu 144 0)
                                    (if r-mem 144 0)
                                    34
                                    (if r-gpu 144 0)
                                    (if r-vrm 144 0)
                                    (if has-top 0 136)
                                    (* 6 (max 0 (1- (length chips)))))))
                      (outer-align (if (eq place :top) :end :start))
                      (outer-pad (if (eq place :top) (list 0 0 1 0) (list 1 0 0 0))))
                 (ui :row :width w :height h :align outer-align :justify :center :padding outer-pad
                     :children (list
                                (ui :row :width cap-w :height 44 :radius 8
                                    :border 2 :border-color ink
                                    :background (rk--cel3 175
                                                          (rk--c pal :spine-hi)
                                                          (rk--c pal :spine-mid)
                                                          (rk--c pal :spine-lo)
                                                          0.26d0 0.74d0)
                                    :shadow (list (list 2 2 0 0 sh)
                                                  (list 2 2 0 0 (rk--c pal :spec-soft) :inset)
                                                  (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
                                    :align :center :justify :center
                                    :padding (list 0 8 0 8) :gap 6
                                    :children chips))))
               (let ((modules
                       (remove nil
                               (list
                                (rk--clock-module pal)
                                (when r-cpu
                                  (rk--gauge-module pal "CPU" (getf r-cpu :value) (getf r-cpu :percent)
                                                    (rk--c pal :bar-cpu-hi) (rk--c pal :bar-cpu-lo)))
                                (when r-mem
                                  (rk--gauge-module pal "MEM" (getf r-mem :value) (getf r-mem :percent)
                                                    (rk--c pal :bar-mem-hi) (rk--c pal :bar-mem-lo)))
                                (rk--core-module pal)
                                (when r-gpu
                                  (rk--gauge-module pal "GPU" (getf r-gpu :value) (getf r-gpu :percent)
                                                    (rk--c pal :bar-gpu-hi) (rk--c pal :bar-gpu-lo)))
                                (when r-vrm
                                  (rk--gauge-module pal "VRM" (getf r-vrm :value) (getf r-vrm :percent)
                                                    (rk--c pal :bar-vrm-hi) (rk--c pal :bar-vrm-lo)))
                                (rk--date-module pal)))))
                 (ui :column :width w :height h :align :center :justify :center
                     :children (list
                                (ui :column :width 44 :radius 8
                                    :border 2 :border-color ink
                                    :background (rk--cel3 98
                                                          (rk--c pal :spine-hi)
                                                          (rk--c pal :spine-mid)
                                                          (rk--c pal :spine-lo)
                                                          0.26d0 0.74d0)
                                    :shadow (list (list 2 3 0 0 sh)
                                                  (list 2 2 0 0 (rk--c pal :spec-soft) :inset)
                                                  (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
                                    :align :center :justify :center
                                    :padding (list 6 0 6 0) :gap 5
                                    :children modules)))))))
    (shell-surface
     (intern (format nil "RK-BAR-~A" tag) :keyword)
     body
     :output (getf output :name)
     :anchors (if (getf strip :edge) (list (getf strip :edge)) '(:top :left))
     :width w :height h
     :margin (if (getf strip :edge) 0
                 (rail--surface-margin output (getf strip :x) (getf strip :y)))
     :exclusive-zone (getf strip :zone 0)
     :layer (or (getf context :layer) :top) :background "#00000000" :click-through t)))

(defun rk--bg-surface (look rk output mode now epoch)
  (let* ((wipe-at (getf rk :theme-wipe-at))
         (wipe-dur 0.34d0)
         (wiping (and wipe-at (< (- now wipe-at) (+ wipe-dur 0.06d0))))
         (prev-mode (or (getf rk :theme-prev) mode))
         (from-light (if (eq prev-mode :light) 1.0d0 0.0d0))
         (to-light (if (eq mode :light) 1.0d0 0.0d0))
         (w-start (if wiping (- wipe-at epoch) -1.0d5))
         (until (if wiping (max 0.0d0 (+ (- wipe-at epoch) wipe-dur 0.04d0)) 0.0d0)))
    (shell-surface
     :radiant-kinetic-bg
     (ui :stack)
     :output (getf output :name)
     :anchors '(:top :left)
     :width (getf output :width)
     :height (getf output :height)
     :layer :background
     :click-through t
     :background (list :shader (getf look :bg-shader)
                       :data (list (if wiping from-light to-light)
                                   to-light
                                   w-start
                                   wipe-dur)
                       :clock epoch
                       :until until))))

(defun rk--flow-surface (look rk output snapshot carried key-id side now epoch metrics bar-metrics layer)
  (let* ((mode (rk--mode snapshot))
         (mode-light (if (eq mode :light) 1.0d0 0.0d0))
         (has-spine (if metrics 1.0d0 0.0d0))
         (visible-ids (loop for entry in carried
                            for id = (getf entry :id)
                            for box = (rail--layout-entry snapshot id)
                            when (and box (getf box :visible) (rk--on-output-p output box))
                            collect id))
         (prev-id (getf rk :prev-id))
         (raw-ids (remove-duplicates
                   (remove nil (append (when key-id (list key-id))
                                       (when prev-id (list prev-id))
                                       visible-ids))
                   :from-end t))
         (win-ids (subseq raw-ids 0 (min 8 (length raw-ids))))
         (focus-idx (or (and key-id (position key-id win-ids)) -1))
         (old-idx (or (and prev-id (position prev-id win-ids)) -1))
         (sw-at (getf rk :switch-at))
         (sw-dur (or (getf rk :switch-dur) 0.36d0))
         (sw-active (and sw-at (< (- now sw-at) (+ sw-dur 0.09d0))))
         (sw-start (if sw-active (- sw-at epoch) -1.0d5))
         (sw-flow (cond ((not sw-active) -1.0d0)
                        ((eq (getf rk :switch-flow) :siphon) 1.0d0)
                        (t 0.0d0)))
         (sw-kind (if (eq (getf rk :switch-kind) :vertical) 1.0d0 0.0d0))
         (sw-until (if sw-active (max 0.0d0 (+ (- sw-at epoch) sw-dur 0.08d0)) 0.0d0))
         (rot-at (getf rk :arrow-rot-at))
         (rot-dur (or (getf rk :arrow-rot-dur) 0.32d0))
         (rot-active (and rot-at (< (- now rot-at) (+ rot-dur 0.05d0))))
         (rot-start (if rot-active (- rot-at epoch) -1.0d5))
         (rot-until (if rot-active (max 0.0d0 (+ (- rot-at epoch) rot-dur 0.04d0)) 0.0d0))
         (move-at (getf rk :layout-move-at))
         (move-dur 0.24d0)
         (moving (and move-at (< (- now move-at) move-dur)))
         (move-end (if moving (max 0.0d0 (+ (- move-at epoch) move-dur)) -1.0d5))
         (move-until (if moving (max 0.0d0 (+ (- move-at epoch) move-dur 0.02d0)) 0.0d0))
         (v-on (getf rk :voice-active))
         (v-since-at (getf rk :voice-since))
         (v-fade-at (getf rk :voice-fade))
         (v-sample-at (getf rk :voice-sample-at))
         (v-settle 0.45d0)
         (v-fading (and (not v-on) v-fade-at (< (- now v-fade-at) (+ v-settle 0.06d0))))
         (v-active (if v-on 1.0d0 0.0d0))
         (v-since (if v-since-at (- v-since-at epoch) -1.0d5))
         (v-fade (if v-fading (- v-fade-at epoch) -1.0d5))
         (v-sample (if v-sample-at (- v-sample-at epoch) -1.0d5))
         (v-level (if (or v-on v-fading) (or (getf rk :voice-level) 0.0d0) 0.0d0))
         (v-peak (if (or v-on v-fading) (or (getf rk :voice-peak) 0.0d0) 0.0d0))
         (v-hist (getf rk :voice-hist))
         (v-has-energy (or (> v-level 0.01d0)
                           (> v-peak 0.01d0)
                           (some (lambda (x) (> x 0.01d0)) v-hist)))
         (v-until (cond ((and v-on v-has-energy) 1.0d6)
                        ((and v-on v-sample-at (< (- now v-sample-at) 0.65d0))
                         (max 0.0d0 (+ (- v-sample-at epoch) 0.65d0)))
                        (v-fading (max 0.0d0 (+ (- v-fade-at epoch) v-settle 0.05d0)))
                        (t 0.0d0)))
         (wipe-at (getf rk :theme-wipe-at))
         (wipe-dur 0.34d0)
         (prev-mode (or (getf rk :theme-prev) mode))
         (wiping (and wipe-at
                      (not (eq prev-mode mode))
                      (< (- now wipe-at) (+ wipe-dur 0.06d0))))
         (wipe-start (if wiping (- wipe-at epoch) -1.0d5))
         (wipe-from (if (eq prev-mode :light) 1.0d0 0.0d0))
         (wipe-until (if wiping (max 0.0d0 (+ (- wipe-at epoch) wipe-dur 0.04d0)) 0.0d0))
         (flow-until (max sw-until rot-until move-until v-until wipe-until))
         (hist (loop for i below 16
                     collect (or (nth i v-hist) 0.0d0)))
         (docked (loop for i below 8
                       for wid = (nth i win-ids)
                       for box = (and wid (rail--layout-entry snapshot wid))
                       append (if (and box (getf box :visible))
                                  (list (coerce (getf box :x) 'double-float)
                                        (coerce (getf box :y) 'double-float))
                                  (list -10000.0d0 -10000.0d0))))
         (sp-x0 (if metrics (coerce (getf metrics :x0) 'double-float) 0.0d0))
         (sp-y0 (if metrics (coerce (getf metrics :y0) 'double-float) 0.0d0))
         (sp-x1 (if metrics (coerce (getf metrics :x1) 'double-float) 0.0d0))
         (sp-y1 (if metrics (coerce (getf metrics :y1) 'double-float) 0.0d0))
         (sp-cy (if metrics
                    (coerce (getf metrics :core-y) 'double-float)
                    (+ (coerce (getf output :y) 'double-float)
                       (* 0.5d0 (coerce (getf output :height) 'double-float)))))
         (has-bar-core (if (and (not metrics) (getf bar-metrics :has-core)) 1.0d0 0.0d0))
         (bar-cx (coerce (or (getf bar-metrics :core-x) 0.0d0) 'double-float))
         (bar-cy (coerce (or (getf bar-metrics :core-y) 0.0d0) 'double-float))
         (bot-box (or (getf bar-metrics :bot-box) (list -1.0d5 -1.0d5 -1.0d5 -1.0d5)))
         (top-box (or (getf bar-metrics :top-box) (list -1.0d5 -1.0d5 -1.0d5 -1.0d5)))
         (data (append
                (list mode-light
                      (coerce focus-idx 'double-float)
                      (coerce old-idx 'double-float)
                      (rk--side-sign side)
                      sw-start
                      sw-dur
                      sw-flow
                      (rk--side-sign (getf rk :prev-side))
                      v-active
                      v-since
                      v-fade
                      v-settle
                      v-level
                      v-peak
                      sp-x0
                      sp-y0
                      sp-x1
                      sp-y1
                      sp-cy
                      (coerce (getf output :x) 'double-float)
                      (coerce (getf output :y) 'double-float)
                      6.0d0
                      wipe-start
                      wipe-dur)
                hist
                docked
                (list (if wiping wipe-from mode-light)
                      (if wiping 1.0d0 0.0d0)
                      has-spine
                      v-sample
                      (coerce (or (getf rk :arrow-from) (coerce pi 'double-float)) 'double-float)
                      (coerce (or (getf rk :arrow-to) (coerce pi 'double-float)) 'double-float)
                      rot-start
                      rot-dur
                      sw-kind
                      (coerce (or (getf rk :v-dir) 1.0d0) 'double-float)
                      (coerce (or (getf rk :v-old-cy) sp-cy) 'double-float)
                      (coerce (or (getf rk :v-new-cy) sp-cy) 'double-float)
                      move-end
                      (coerce (or (getf rk :h-dir) 1.0d0) 'double-float)
                      has-bar-core
                      bar-cx
                      bar-cy)
                bot-box
                top-box)))
    (shell-surface
     :radiant-kinetic-flow
     (ui :stack)
     :output (getf output :name)
     :anchors '(:top :left)
     :width (getf output :width)
     :height (getf output :height)
     :layer layer
     :click-through t
     :background (list :shader (getf look :flow-shader)
                       :data data
                       :windows win-ids
                       :clock epoch
                       :until flow-until))))

(defun rail-radiant-kinetic--draw (look context)
  (destructuring-bind (&key output snapshot state carried key side seam strips now epoch voice levels layer &allow-other-keys)
      context
    (let* ((rk (rk--store state))
           (mode (rk--mode snapshot))
           (pal (rk--pal mode))
           (key-id (and key (getf key :id)))
           (draw-layer (or layer :top))
           (bars (remove seam strips))
           (has-top (some (lambda (strip) (eq (getf strip :place) :top)) bars)))
      (rk--update-theme rk mode now)
      (rk--update-layout-motion rk snapshot output carried now)
      (rk--update-focus rk snapshot key-id side seam now)
      (rk--update-voice rk voice levels now)
      (let ((metrics (when seam (rk--spine-metrics state seam)))
            (bar-metrics (rk--bar-metrics state bars has-top)))
        (append
         (list (rk--bg-surface look rk output mode now epoch))
         (loop for entry in carried
               for id = (getf entry :id)
               collect (window-properties
                        id
                        :shader (getf look :drag-shader)
                        :shader-grid '(24 . 14)
                        :shader-margin 112
                        :shader-settle 0.65d0
                        :radius 6
                        :blur nil
                        :border (list :focused "#00000000" :unfocused "#00000000")))
         (when metrics
           (list (rk--spine-surface pal context metrics)))
         (loop for strip in bars
               collect (rk--bar-surface pal context rk strip has-top))
         (list (rk--flow-surface look rk output snapshot carried key-id side now epoch metrics bar-metrics draw-layer)))))))

(defparameter +rail-radiant-kinetic+
  (list :draw #'rail-radiant-kinetic--draw
        :backdrop t
        :settle 0.36d0
        :strip-height 48
        :radius 6
        :frame (list :edge 9 :title 0 :seam 64)))

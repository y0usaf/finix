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
          :cell-hi "#25395EFF"
          :cell-lo "#131E36FF"
          :cell-spec "#8CEEFF99"
          :well "#070C18FF"
          :tab-unfocused-hi "#2B4068FF"
          :tab-unfocused-lo "#16223BFF"
          :tab-unfocused-fg "#D8EAFFFF"
          :tab-focused-fg "#060912FF"
          :label "#6CE8FFFF"
          :value "#F2F9FFFF"
          :stamp-hi "#F7FBFFFF"
          :stamp-lo "#CCE1F8FF"
          :stamp-fg "#060912FF"
          :stamp-sub "#134DB8FF"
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
           :cell-hi "#FAFDFFFF"
           :cell-lo "#D4E5F8FF"
           :cell-spec "#FFFFFFEE"
           :well "#0A1324FF"
           :tab-unfocused-hi "#F6FAFFFF"
           :tab-unfocused-lo "#CCE0F6FF"
           :tab-unfocused-fg "#0A1224FF"
           :tab-focused-fg "#060912FF"
           :label "#104CB8FF"
           :value "#060912FF"
           :stamp-hi "#223A6BFF"
           :stamp-lo "#0E1A33FF"
           :stamp-fg "#F5FAFFFF"
           :stamp-sub "#72EAFFFF"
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
                  :focus-rect nil :v-old-cy 0.0d0 :v-new-cy 0.0d0 :v-dir 1.0d0
                  :switch-at nil :switch-flow nil :switch-dur 0.36d0 :switch-kind :horizontal
                  :arrow-from (coerce pi 'double-float) :arrow-to (coerce pi 'double-float)
                  :arrow-rot-at nil :arrow-rot-dur 0.32d0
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

(defun rk--clamp-title (title)
  (let ((clean (string-upcase (string-trim '(#\Space #\Tab #\Newline) (or title "")))))
    (cond ((= (length clean) 0) "WINDOW")
          ((> (length clean) 26) (concatenate 'string (subseq clean 0 24) ".."))
          (t clean))))

(defun rk--window-title (snapshot id)
  (let ((w (find id (context snapshot :windows) :key (lambda (x) (getf x :id)))))
    (or (let ((t1 (getf w :title))) (and t1 (plusp (length t1)) t1))
        (getf w :app-id)
        "")))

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

(defun rk--start-arrow-rot (rk side now rapid)
  (let ((cur-ang (rk--current-arrow-angle rk now))
        (dst-ang (rk--side-angle side)))
    (setf (getf rk :arrow-from) cur-ang
          (getf rk :arrow-to) dst-ang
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
       (let ((ang (rk--side-angle side)))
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
              (flipped-lr (and seam prev-side side (not (eq prev-side side))))
              (old-box (rail--layout-entry snapshot cur))
              (old-rect-now (rk--box-rect old-box))
              (saved-old-rect (getf rk :focus-rect))
              (new-cy (if new-rect (* 0.5d0 (+ (second new-rect) (fourth new-rect))) 0.0d0))
              (old-cy-now (when old-rect-now (* 0.5d0 (+ (second old-rect-now) (fourth old-rect-now)))))
              (old-cy-saved (when saved-old-rect (* 0.5d0 (+ (second saved-old-rect) (fourth saved-old-rect)))))
              (v-dir (cond
                       ((and old-cy-now new-rect (> (abs (- new-cy old-cy-now)) 4.0d0))
                        (if (> new-cy old-cy-now) 1.0d0 -1.0d0))
                       ((and old-cy-saved new-rect (> (abs (- new-cy old-cy-saved)) 4.0d0))
                        (if (> new-cy old-cy-saved) 1.0d0 -1.0d0))
                       (t (or (rk--column-dir snapshot side cur key-id) 1.0d0))))
              (v-old-cy (cond
                          ((and old-cy-now new-rect (> (abs (- new-cy old-cy-now)) 4.0d0))
                           (max (- (second new-rect) 24.0d0)
                                (min (+ (fourth new-rect) 24.0d0) old-cy-now)))
                          ((and old-cy-saved new-rect (> (abs (- new-cy old-cy-saved)) 4.0d0))
                           old-cy-saved)
                          (new-rect
                           (if (> v-dir 0.0d0) (- (second new-rect) 16.0d0) (+ (fourth new-rect) 16.0d0)))
                          (t 0.0d0))))
         (setf (getf rk :prev-id) cur
               (getf rk :focus-id) key-id
               (getf rk :prev-side) prev-side
               (getf rk :curr-side) side
               (getf rk :focus-rect) (or new-rect (getf rk :focus-rect))
               (getf rk :switch-at) now
               (getf rk :switch-flow) (if rapid :pour :siphon))
         (if flipped-lr
             (progn
               (setf (getf rk :switch-kind) :horizontal
                     (getf rk :switch-dur) (if rapid 0.18d0 0.36d0))
               (rk--start-arrow-rot rk side now rapid))
             (progn
               (setf (getf rk :switch-kind) :vertical
                     (getf rk :switch-dur) (if rapid 0.18d0 0.30d0)
                     (getf rk :v-dir) v-dir
                     (getf rk :v-old-cy) v-old-cy
                     (getf rk :v-new-cy) new-cy)
               (when (and seam side (null prev-side))
                 (let ((ang (rk--side-angle side)))
                   (setf (getf rk :arrow-from) ang
                         (getf rk :arrow-to) ang
                         (getf rk :arrow-rot-at) nil)))))))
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
                 (getf rk :switch-flow) (if rapid :pour :siphon)
                 (getf rk :switch-dur) (if rapid 0.18d0 0.32d0))
           (rk--start-arrow-rot rk side now rapid))))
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
        (ink (rk--c pal :ink)))
    (ui :column :width 24 :height 52 :radius 5
        :border 1.5d0 :border-color ink
        :background (rk--cel3 135
                              (rk--c pal :cyan-hi)
                              (rk--c pal :cyan-mid)
                              (rk--c pal :cobalt-lo)
                              0.28d0 0.74d0)
        :shadow (list (list 1 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :cobalt-inset) :inset))
        :align :center :justify :center :gap 2
        :children (list (rk--text hh ink 11 "IBM Plex Mono")
                        (ui :rect :width 14 :height 2 :background ink)
                        (rk--text mm ink 11 "IBM Plex Mono")))))

(defun rk--gauge-module (pal label value percent hi lo)
  (let* ((ink (rk--c pal :ink))
         (pct (max 0.0d0 (min 100.0d0 (coerce (or percent 0) 'double-float))))
         (bar-w (max 2 (round (* 14.0d0 (/ pct 100.0d0)))))
         (val-sz (if (> (length value) 3) 7 8)))
    (ui :column :width 24 :height 46 :radius 4
        :border 1.5d0 :border-color ink
        :background (rk--cel2 140
                              (rk--c pal :cell-hi)
                              (rk--c pal :cell-lo)
                              0.46d0)
        :shadow (list (list 1 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :cell-spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
        :align :center :justify :center :gap 2
        :children (list
                   (rk--text label (rk--c pal :label) 7 "IBM Plex Mono")
                   (rk--text value (rk--c pal :value) val-sz "IBM Plex Mono")
                   (ui :row :width 18 :height 6 :radius 2
                       :border 1.5d0 :border-color ink
                       :background (rk--c pal :well)
                       :align :center :justify :start :padding (list 0 0 0 1)
                       :children (list
                                  (ui :rect :width bar-w :height 3 :radius 1
                                      :background (rk--cel2 180 hi lo 0.45d0))))))))

(defun rk--core-module (pal)
  (let ((ink (rk--c pal :ink)))
    (ui :column :width 24 :height 38 :radius 8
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
    (ui :column :width 24 :height 48 :radius 5
        :border 1.5d0 :border-color ink
        :background (rk--cel2 140
                              (rk--c pal :stamp-hi)
                              (rk--c pal :stamp-lo)
                              0.45d0)
        :shadow (list (list 1 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
        :align :center :justify :center :gap 1
        :children (list (rk--text day (rk--c pal :stamp-sub) 7 "IBM Plex Mono")
                        (rk--text num (rk--c pal :stamp-fg) 11 "IBM Plex Mono")
                        (rk--text mon (rk--c pal :stamp-sub) 7 "IBM Plex Mono")))))

(defun rk--spine-metrics (state seam)
  (let* ((readings (rk--readings state))
         (r-cpu (nth 0 readings))
         (r-mem (nth 1 readings))
         (r-gpu (nth 2 readings))
         (r-vrm (nth 3 readings))
         (above (+ 8 52 6 (if r-cpu 52 0) (if r-mem 52 0)))
         (below (+ (if r-gpu 52 0) (if r-vrm 52 0) 6 48 8))
         (total-h (+ above 38 below))
         (cx (+ (getf seam :x) (floor (getf seam :width) 2)))
         (cy (+ (getf seam :y) (floor (getf seam :height) 2)))
         (top-y (- cy (floor total-h 2)))
         (core-y (+ top-y above 19)))
    (list :cx cx :cy cy :w 30 :h total-h
          :x0 (- cx 15) :y0 top-y :x1 (+ cx 15) :y1 (+ top-y total-h)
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
         (surf-w 34)
         (surf-x (- cx 17))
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
                          (ui :rect :width 18 :height 8 :radius 3
                              :border 2 :border-color ink
                              :background (rk--cel2 180 (rk--c pal :cyan-hi) (rk--c pal :cyan-mid) 0.45d0)
                              :shadow (list (list 2 2 0 0 sh)
                                            (list 0 2 0 0 (rk--c pal :spec) :inset)))
                          (ui :rect :width 8 :height (max 100 (- out-h 120)) :radius 0
                              :border 2 :border-color ink
                              :background (rk--cel2 90 (rk--c pal :strut-hi) (rk--c pal :strut-lo) 0.45d0)
                              :shadow (list (list 2 0 0 0 sh)
                                            (list 2 0 0 0 (rk--c pal :spec-soft) :inset)))
                          (ui :rect :width 18 :height 8 :radius 3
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
                                         (ui :column :width spine-w :height spine-h :radius 7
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
                                             :padding (list 8 0 8 0) :gap 6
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
        (hm (clock-text "%H:%M")))
    (ui :row :height 24 :radius 5
        :border 2 :border-color ink
        :background (rk--cel3 135
                              (rk--c pal :cyan-hi)
                              (rk--c pal :cyan-mid)
                              (rk--c pal :cobalt-lo)
                              0.28d0 0.74d0)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :cobalt-inset) :inset))
        :align :center :justify :center :padding (list 0 9 0 9)
        :children (list (rk--text hm ink 11 "IBM Plex Mono")))))

(defun rk--bar-date-chip (pal)
  (let ((ink (rk--c pal :ink))
        (day (string-upcase (clock-text "%a")))
        (rest-str (string-upcase (clock-text "%d %b"))))
    (ui :row :height 24 :radius 5
        :border 2 :border-color ink
        :background (rk--cel2 140
                              (rk--c pal :stamp-hi)
                              (rk--c pal :stamp-lo)
                              0.45d0)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
        :align :center :justify :center :padding (list 0 9 0 9) :gap 5
        :children (list (rk--text day (rk--c pal :stamp-sub) 9 "IBM Plex Mono")
                        (rk--text rest-str (rk--c pal :stamp-fg) 10 "IBM Plex Mono")))))

(defun rk--bar-gauge-chip (pal label value percent hi lo)
  (let* ((ink (rk--c pal :ink))
         (pct (max 0.0d0 (min 100.0d0 (coerce (or percent 0) 'double-float))))
         (bar-w (max 3 (round (* 22.0d0 (/ pct 100.0d0))))))
    (ui :row :height 24 :radius 5
        :border 2 :border-color ink
        :background (rk--cel2 140
                              (rk--c pal :cell-hi)
                              (rk--c pal :cell-lo)
                              0.46d0)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :cell-spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
        :align :center :justify :center :padding (list 0 7 0 7) :gap 5
        :children (list
                   (rk--text label (rk--c pal :label) 8 "IBM Plex Mono")
                   (rk--text value (rk--c pal :value) 10 "IBM Plex Mono")
                   (ui :row :width 26 :height 7 :radius 2
                       :border 1.5d0 :border-color ink
                       :background (rk--c pal :well)
                       :align :center :justify :start :padding (list 0 0 0 1)
                       :children (list
                                  (ui :rect :width bar-w :height 4 :radius 1
                                      :background (rk--cel2 180 hi lo 0.45d0))))))))

(defun rk--bar-core-chip (pal voice-hot)
  (let ((ink (rk--c pal :ink))
        (hi (if voice-hot (rk--c pal :voice-hi) (rk--c pal :spec)))
        (mid (if voice-hot (rk--c pal :voice-mid) (rk--c pal :cyan-mid)))
        (lo (if voice-hot (rk--c pal :voice-lo) (rk--c pal :cobalt-lo))))
    (ui :row :width 24 :height 24 :radius 7
        :border 2 :border-color ink
        :background (rk--radial3 0.34d0 0.28d0 0.80d0 0.80d0 hi mid lo 0.28d0 0.66d0)
        :shadow (list (list 2 2 0 0 (rk--c pal :shadow))
                      (list 2 2 0 0 (rk--c pal :spec) :inset)
                      (list -2 -2 0 0 (rk--c pal :cobalt-inset) :inset))
        :align :center :justify :center
        :children (list (ui :rect :width 6 :height 6 :radius 2 :background ink)))))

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
               (let ((chips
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
                                    (unless has-top (rk--bar-date-chip pal)))))))
                 (ui :row :width w :height h :align :center :justify :center
                     :children (list
                                (ui :row :height 32 :radius 8
                                    :border 2 :border-color ink
                                    :background (rk--cel3 175
                                                          (rk--c pal :spine-hi)
                                                          (rk--c pal :spine-mid)
                                                          (rk--c pal :spine-lo)
                                                          0.26d0 0.74d0)
                                    :shadow (list (list 3 3 0 0 sh)
                                                  (list 2 2 0 0 (rk--c pal :spec-soft) :inset)
                                                  (list -2 -2 0 0 (rk--c pal :deep-inset) :inset))
                                    :align :center :justify :center
                                    :padding (list 0 7 0 7) :gap 6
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
                                (ui :column :width 30 :radius 7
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
                                    :padding (list 8 0 8 0) :gap 6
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

(defun rk--window-chrome (pal output snapshot entry focused &optional (layer :top))
  (let* ((id (getf entry :id))
         (box (rail--layout-entry snapshot id)))
    (when (and box (getf box :visible) (rk--on-output-p output box))
      (let* ((wx (- (getf box :x) (getf output :x)))
             (wy (- (getf box :y) (getf output :y)))
             (ww (getf box :width))
             (wh (getf box :height))
             (ink (rk--c pal :ink))
             (title (rk--clamp-title (rk--window-title snapshot id)))
             (tab-w (max 132 (min 288 (+ 44 (* 7 (length title))))))
             (tab-h 22)
             (tab-x (+ wx 16))
             (tab-y (max 2 (- wy 28)))
             (tab-bg (if focused
                         (rk--cel3 145
                                   (rk--c pal :cyan-hi)
                                   (rk--c pal :cyan-mid)
                                   (rk--c pal :cobalt-lo)
                                   0.30d0 0.76d0)
                         (rk--cel2 150
                                   (rk--c pal :tab-unfocused-hi)
                                   (rk--c pal :tab-unfocused-lo)
                                   0.48d0)))
             (tab-fg (if focused
                         (rk--c pal :tab-focused-fg)
                         (rk--c pal :tab-unfocused-fg))))
        (remove
         nil
         (list
          (shell-surface
           (intern (format nil "RK-TAB-~D" id) :keyword)
           (ui :row :width (+ tab-w 8) :height (+ tab-h 8) :align :start :justify :start
               :children (list
                          (ui :row :width tab-w :height tab-h :radius 5
                              :border 2 :border-color ink
                              :background tab-bg
                              :shadow (list (list 3 3 0 0 (rk--c pal :shadow))
                                            (list 3 3 0 0 (rk--c pal :spec) :inset)
                                            (list -2 -2 0 0 (if focused
                                                                (rk--c pal :cobalt-inset)
                                                                (rk--c pal :deep-inset)) :inset))
                              :align :center :justify :start :padding (list 0 9 0 7) :gap 6
                              :children (list
                                         (ui :rect :width 7 :height 7 :radius 2
                                             :border 1.5d0 :border-color ink
                                             :background (if focused
                                                             (rk--c pal :spec)
                                                             (rk--c pal :cyan-mid)))
                                         (rk--text title tab-fg 10 "IBM Plex Mono")))))
           :output (getf output :name) :anchors '(:top :left)
           :margin (list tab-y 0 0 tab-x)
           :width (+ tab-w 8) :height (+ tab-h 8)
           :layer layer :background "#00000000" :click-through t :attach id)
          (when focused
            (shell-surface
             (intern (format nil "RK-NOTCH-~D" id) :keyword)
             (ui :row :width 64 :height 20 :align :start :justify :start
                 :children (list
                            (ui :row :width 54 :height 12 :radius 4
                                :border 2 :border-color ink
                                :background (rk--cel2 120
                                                      (rk--c pal :cyan-hi)
                                                      (rk--c pal :cyan-mid)
                                                      0.42d0)
                                :shadow (list (list 2 3 0 0 (rk--c pal :shadow))
                                              (list 2 2 0 0 (rk--c pal :spec) :inset))
                                :align :center :justify :center :gap 4
                                :children (list
                                           (ui :rect :width 12 :height 3 :background ink)
                                           (ui :rect :width 5 :height 3 :background ink)
                                           (ui :rect :width 3 :height 3 :background ink)))))
             :output (getf output :name) :anchors '(:top :left)
             :margin (list (max 0 (- (+ wy wh) 3)) 0 0 (max 0 (- (+ wx ww) 70)))
             :width 64 :height 20
             :layer layer :background "#00000000" :click-through t :attach id))))))))

(defun rk--bg-surface (look rk output mode now epoch)
  (let* ((to-light (if (eq mode :light) 1.0d0 0.0d0))
         (prev-mode (getf rk :theme-prev))
         (from-light (if (eq prev-mode :light) 1.0d0 0.0d0))
         (wipe-at (getf rk :theme-wipe-at))
         (wipe-dur 0.38d0)
         (wiping (and wipe-at
                      (not (eq mode prev-mode))
                      (< (- now wipe-at) (+ wipe-dur 0.06d0))))
         (clk (if wiping wipe-at epoch))
         (until (if wiping (+ wipe-dur 0.03d0) 0.0d0)))
    (shell-surface
     :radiant-kinetic-bg
     (ui :stack)
     :output (getf output :name)
     :anchors '(:top :right :bottom :left)
     :layer :background
     :click-through t
     :background (append (list :shader (getf look :bg-shader)
                               :data (list to-light
                                           (if wiping from-light to-light)
                                           0.0d0
                                           wipe-dur)
                               :clock clk
                               :until until)
                         (when (tomoe-shader-option-known-p :opaque)
                           (list :opaque t))))))

(defun rk--flow-surface (look rk output snapshot carried key-id side now epoch metrics layer)
  (let* ((mode (rk--mode snapshot))
         (mode-light (if (eq mode :light) 1.0d0 0.0d0))
         (has-spine (if metrics 1.0d0 0.0d0))
         (prev-id (getf rk :prev-id))
         (all-ids (remove-duplicates
                   (remove nil
                           (append (list key-id prev-id)
                                   (loop for entry in carried
                                         for id = (getf entry :id)
                                         for box = (rail--layout-entry snapshot id)
                                         when (and box (getf box :visible) (rk--on-output-p output box))
                                           collect id)))
                   :from-end t))
         (win-ids (subseq all-ids 0 (min 8 (length all-ids))))
         (focus-idx (or (and key-id (position key-id win-ids)) -1))
         (old-idx (or (and prev-id (position prev-id win-ids)) -1))
         (sw-at (getf rk :switch-at))
         (sw-dur (or (getf rk :switch-dur) 0.36d0))
         (sw-flow-sym (getf rk :switch-flow))
         (sw-kind (if (eq (getf rk :switch-kind) :vertical) 1.0d0 0.0d0))
         (sw-active (and sw-at (< (- now sw-at) (+ sw-dur 0.14d0))))
         (sw-start (if sw-active (- sw-at epoch) -1.0d5))
         (sw-flow (if sw-active (if (eq sw-flow-sym :siphon) 1.0d0 0.0d0) -1.0d0))
         (sw-until (if sw-active (max 0.0d0 (+ (- sw-at epoch) sw-dur 0.11d0)) 0.0d0))
         (rot-at (getf rk :arrow-rot-at))
         (rot-dur (max 0.05d0 (or (getf rk :arrow-rot-dur) 0.32d0)))
         (rot-active (and metrics rot-at (< (- now rot-at) (+ rot-dur 0.06d0))))
         (rot-start (if rot-active (- rot-at epoch) -1.0d5))
         (rot-until (if rot-active (max 0.0d0 (+ (- rot-at epoch) rot-dur 0.04d0)) 0.0d0))
         (v-act (getf rk :voice-active))
         (v-since-at (getf rk :voice-since))
         (v-fade-at (getf rk :voice-fade))
         (v-sample-at (or (getf rk :voice-sample-at) v-since-at))
         (v-hist (getf rk :voice-hist))
         (v-level (or (getf rk :voice-level) 0.0d0))
         (v-peak (or (getf rk :voice-peak) 0.0d0))
         (v-has-energy (or (> v-level 0.005d0)
                           (some (lambda (x) (> x 0.005d0)) v-hist)))
         (v-active (if v-act 1.0d0 0.0d0))
         (v-since (if v-since-at (- v-since-at epoch) -1.0d5))
         (v-fade (if (and (not v-act) v-fade-at) (- v-fade-at epoch) -1.0d0))
         (v-sample (if v-sample-at (- v-sample-at epoch) -1.0d5))
         (v-settle 0.45d0)
         (v-until (cond
                    ((and v-act v-has-energy v-sample-at (< (- now v-sample-at) 0.80d0))
                     (max 0.0d0 (+ (- v-sample-at epoch) 0.78d0)))
                    ((and (not v-act) v-fade-at (< (- now v-fade-at) 0.50d0))
                     (max 0.0d0 (+ (- v-fade-at epoch) 0.48d0)))
                    (t 0.0d0)))
         (wipe-at (getf rk :theme-wipe-at))
         (prev-mode (getf rk :theme-prev))
         (wipe-dur 0.38d0)
         (wiping (and wipe-at
                      (not (eq mode prev-mode))
                      (< (- now wipe-at) (+ wipe-dur 0.06d0))))
         (wipe-start (if wiping (- wipe-at epoch) -1.0d5))
         (wipe-from (if (eq prev-mode :light) 1.0d0 0.0d0))
         (wipe-until (if wiping (max 0.0d0 (+ (- wipe-at epoch) wipe-dur 0.04d0)) 0.0d0))
         (flow-until (max sw-until rot-until v-until wipe-until))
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
                      (coerce (or (getf rk :v-new-cy) sp-cy) 'double-float)))))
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
      (rk--update-focus rk snapshot key-id side seam now)
      (rk--update-voice rk voice levels now)
      (let ((metrics (when seam (rk--spine-metrics state seam))))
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
         (list (rk--flow-surface look rk output snapshot carried key-id side now epoch metrics draw-layer))
         (loop for strip in bars
               collect (rk--bar-surface pal context rk strip has-top))
         (loop for entry in carried
               append (rk--window-chrome pal output snapshot entry (eql (getf entry :id) key-id) draw-layer)))))))

(defparameter +rail-radiant-kinetic+
  (list :draw #'rail-radiant-kinetic--draw
        :backdrop t
        :settle 0.36d0
        :strip-height 40
        :radius 6
        :frame (list :edge 18 :title 20 :seam (thread-design--geom :seam-width))))

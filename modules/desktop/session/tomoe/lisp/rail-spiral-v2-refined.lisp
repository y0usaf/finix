(in-package #:tomoe-user)

(defparameter +sv--inks+
  (list :dark (list :ink "#F6FBFFFF"
                    :label "#9CE0FAFF"
                    :date "#DCF0FFFF"
                    :cyan "#3CF5E8FF"
                    :cyan-dim "#162C3EFF"
                    :hairline "#3CF5E888"
                    :crimson "#FF4A6EFF"
                    :emerald "#48F8BCFF"
                    :deck "#CBE6F8F5"
                    :plate "#050915DE"
                    :plate-hot "#071524E4"
                    :plate-border "#34E8DE88"
                    :plate-border-hot "#4CFCE2DC"
                    :clear "#00000000"
                    :dim "#05060C30")
        :light (list :ink "#0A1426FF"
                     :label "#0A6A80FF"
                     :date "#1A2C46FF"
                     :cyan "#079A92FF"
                     :cyan-dim "#C8DCE4FF"
                     :hairline "#0A8E8888"
                     :crimson "#CC1A40FF"
                     :emerald "#0B8F62FF"
                     :deck "#1A2A40F5"
                     :plate "#F6F9FCE6"
                     :plate-hot "#E8F7F8EE"
                     :plate-border "#0B948C88"
                     :plate-border-hot "#07AE9EDC"
                     :clear "#00000000"
                     :dim "#F2F5FA48")))

(defparameter +sv--mono+ "IBM Plex Mono")
(defparameter +sv--mono-medium+ "IBM Plex Mono Medium")
(defparameter +sv--sans+ "IBM Plex Sans SemiBold")

(defparameter +sv--hist-len+ 24)
(defparameter +sv--bead-w+ 48)
(defparameter +sv--bead-h+ 52)
(defparameter +sv--bead-gap+ 28)
(defparameter +sv--core-gap+ 172)

(defun sv--c (key)
  (getf (getf +sv--inks+ (if (eq *rail--mode* :light) :light :dark)) key))

(defun sv--text (text color size font)
  (ui :text :text text :color color :size size :line-height (round (* size 1.18d0)) :font font))

(defun sv--zeros (n)
  (make-list n :initial-element 0.0d0))

(defun sv--store (state)
  (let ((box (getf (getf state :rail-memo) :sv-box)))
    (if (and box (member :sw-dir-x box))
        box
        (setf (getf (getf state :rail-memo) :sv-box)
              (list :focus-id nil :focus-rect nil :prev-id nil :prev-rect nil :switch-at nil
                    :sw-dir-x 0.0d0 :sw-dir-y 0.0d0
                    :voice-on nil :voice-since nil :voice-fade nil
                    :voice-ref nil :voice-sample-at nil :voice-sample-dt 0.036d0
                    :voice-prev 0.0d0 :voice-curr 0.0d0
                    :voice-swell-prev 0.0d0 :voice-swell 0.0d0
                    :voice-hist (sv--zeros +sv--hist-len+)
                    :day nil :day-from 0.0d0 :day-at nil)))))

(defun sv--rect (box)
  (when (and box (realp (getf box :x)) (realp (getf box :y))
             (realp (getf box :width)) (realp (getf box :height)))
    (let ((x (coerce (getf box :x) 'double-float))
          (y (coerce (getf box :y) 'double-float)))
      (list x y
            (+ x (coerce (getf box :width) 'double-float))
            (+ y (coerce (getf box :height) 'double-float))))))

(defun sv--rect-on-output-p (rect output)
  (when (and rect output (= (length rect) 4))
    (let ((ox (coerce (getf output :x) 'double-float))
          (oy (coerce (getf output :y) 'double-float))
          (ow (coerce (getf output :width) 'double-float))
          (oh (coerce (getf output :height) 'double-float)))
      (and (< (first rect) (+ ox ow))
           (> (third rect) ox)
           (< (second rect) (+ oy oh))
           (> (fourth rect) oy)))))

(defun sv--column-dir (snapshot old-id new-id)
  (let ((cols (state-value snapshot :deck-columns)))
    (when cols
      (loop for side in '(:left :right)
            for col = (getf cols side)
            for p-old = (and col (position old-id col))
            for p-new = (and col (position new-id col))
            when (and p-old p-new (/= p-old p-new))
              return (if (> p-new p-old) 1.0d0 -1.0d0)))))

(defun sv--track-focus (sv snapshot output key-id now)
  (let ((cur (getf sv :focus-id))
        (rect (sv--rect (rail--layout-entry snapshot key-id))))
    (cond ((and key-id (not (eql key-id cur)))
           (let* ((old-now (and cur (sv--rect (rail--layout-entry snapshot cur))))
                  (saved (getf sv :focus-rect))
                  (ref-old (if (and old-now (sv--rect-on-output-p old-now output))
                               old-now
                               (or saved old-now)))
                  (dir-x 0.0d0)
                  (dir-y 0.0d0))
             (when (and ref-old rect)
               (let* ((ocx (* 0.5d0 (+ (first ref-old) (third ref-old))))
                      (ocy (* 0.5d0 (+ (second ref-old) (fourth ref-old))))
                      (ncx (* 0.5d0 (+ (first rect) (third rect))))
                      (ncy (* 0.5d0 (+ (second rect) (fourth rect))))
                      (dx (- ncx ocx))
                      (dy (- ncy ocy))
                      (dist (sqrt (+ (* dx dx) (* dy dy)))))
                 (cond ((> dist 8.0d0)
                        (setf dir-x (/ dx dist)
                              dir-y (/ dy dist)))
                       (t
                        (let* ((o-now-cy (and old-now (* 0.5d0 (+ (second old-now) (fourth old-now)))))
                               (shift-y (and o-now-cy (- ncy o-now-cy))))
                          (setf dir-x 0.0d0
                                dir-y (cond ((and shift-y (> (abs shift-y) 8.0d0))
                                             (if (> shift-y 0.0d0) 1.0d0 -1.0d0))
                                            (t (or (sv--column-dir snapshot cur key-id) 1.0d0)))))))))
             (setf (getf sv :prev-id) cur
                   (getf sv :prev-rect) ref-old
                   (getf sv :focus-id) key-id
                   (getf sv :focus-rect) (or rect saved)
                   (getf sv :switch-at) (and cur now)
                   (getf sv :sw-dir-x) dir-x
                   (getf sv :sw-dir-y) dir-y)))
          ((and rect (sv--rect-on-output-p rect output))
           (setf (getf sv :focus-rect) rect)))))

(defun sv--track-day (sv now)
  (let ((day (if (eq *rail--mode* :light) 1.0d0 0.0d0))
        (cur (getf sv :day)))
    (cond ((null cur)
           (setf (getf sv :day) day (getf sv :day-from) day (getf sv :day-at) nil))
          ((/= day cur)
           (setf (getf sv :day-from) cur (getf sv :day) day (getf sv :day-at) now)))))

(defun sv--day-data (sv now epoch)
  (list (coerce (or (getf sv :day-from) 0.0d0) 'double-float)
        (coerce (or (getf sv :day) 0.0d0) 'double-float)
        (sv--since (getf sv :day-at) now 1.0d0 epoch)))

(defun sv--shape-level (raw)
  (let* ((x (if (realp raw) (max 0.0d0 (min 1.0d0 (coerce raw 'double-float))) 0.0d0))
         (g (max 0.0d0 (min 1.0d0 (/ (- x 0.015d0) 0.055d0))))
         (gate (* g g (- 3.0d0 (* 2.0d0 g)))))
    (* gate (expt x 0.62d0))))

(defun sv--push-hist (hist val)
  (let ((next (cons val (or hist (sv--zeros +sv--hist-len+)))))
    (if (> (length next) +sv--hist-len+)
        (subseq next 0 +sv--hist-len+)
        (append next (sv--zeros (- +sv--hist-len+ (length next)))))))

(defun sv--eval-live (prev curr sample-at sample-dt decay now)
  (if (realp sample-at)
      (let* ((elapsed (max 0.0d0 (- now sample-at)))
             (dt (max 0.024d0 (or sample-dt 0.036d0)))
             (u (min 1.0d0 (/ elapsed dt)))
             (s (* u u (- 3.0d0 (* 2.0d0 u))))
             (val (+ prev (* s (- curr prev))))
             (stale (max 0.0d0 (- elapsed dt))))
        (* val (expt 2.718281828459045d0 (- (* stale decay)))))
      0.0d0))

(defun sv--track-voice (sv voice levels now)
  (cond
    (voice
     (let ((was-on (getf sv :voice-on))
           (changed (not (eq levels (getf sv :voice-ref)))))
       (cond
         ((not was-on)
          (let* ((shaped (if levels (* 0.35d0 (sv--shape-level (first levels))) 0.0d0))
                 (sw (* 0.25d0 shaped)))
            (setf (getf sv :voice-on) t
                  (getf sv :voice-since) now
                  (getf sv :voice-fade) nil
                  (getf sv :voice-ref) levels
                  (getf sv :voice-sample-at) now
                  (getf sv :voice-sample-dt) 0.036d0
                  (getf sv :voice-prev) 0.0d0
                  (getf sv :voice-curr) shaped
                  (getf sv :voice-swell-prev) 0.0d0
                  (getf sv :voice-swell) sw
                  (getf sv :voice-hist) (sv--push-hist (sv--zeros +sv--hist-len+) shaped))))
         (changed
          (let* ((last-at (or (getf sv :voice-sample-at) now))
                 (raw-dt (max 0.0d0 (- now last-at)))
                 (dt (max 0.016d0 (min 0.20d0 raw-dt)))
                 (dt-old (or (getf sv :voice-sample-dt) 0.036d0))
                 (shaped (sv--shape-level (first levels)))
                 (live-cur (sv--eval-live (or (getf sv :voice-prev) 0.0d0)
                                          (or (getf sv :voice-curr) 0.0d0)
                                          last-at dt-old 2.8d0 now))
                 (live-sw (sv--eval-live (or (getf sv :voice-swell-prev) 0.0d0)
                                         (or (getf sv :voice-swell) 0.0d0)
                                         last-at dt-old 1.6d0 now))
                 (tau (if (> shaped live-cur) 0.055d0 0.22d0))
                 (alpha (- 1.0d0 (expt 2.718281828459045d0 (/ (- dt) tau))))
                 (next-cur (+ live-cur (* alpha (- shaped live-cur))))
                 (tau-sw (if (> shaped live-sw) 0.14d0 0.48d0))
                 (alpha-sw (- 1.0d0 (expt 2.718281828459045d0 (/ (- dt) tau-sw))))
                 (next-sw (+ live-sw (* alpha-sw (- shaped live-sw))))
                 (dt-nom (+ (* 0.80d0 dt-old) (* 0.20d0 (max 0.026d0 (min 0.075d0 dt))))))
            (setf (getf sv :voice-ref) levels
                  (getf sv :voice-sample-at) now
                  (getf sv :voice-sample-dt) dt-nom
                  (getf sv :voice-prev) live-cur
                  (getf sv :voice-curr) next-cur
                  (getf sv :voice-swell-prev) live-sw
                  (getf sv :voice-swell) next-sw
                  (getf sv :voice-hist) (sv--push-hist (getf sv :voice-hist) next-cur)))))))
    ((getf sv :voice-on)
     (setf (getf sv :voice-on) nil
           (getf sv :voice-fade) now
           (getf sv :voice-ref) levels))
    ((and (getf sv :voice-fade) (>= (- now (getf sv :voice-fade)) 0.70d0))
     (setf (getf sv :voice-fade) nil
           (getf sv :voice-sample-at) nil
           (getf sv :voice-prev) 0.0d0
           (getf sv :voice-curr) 0.0d0
           (getf sv :voice-swell-prev) 0.0d0
           (getf sv :voice-swell) 0.0d0
           (getf sv :voice-hist) (sv--zeros +sv--hist-len+)))))

(defun sv--since (at now span epoch)
  (if (and at (< (- now at) span)) (coerce (- at epoch) 'double-float) -1.0d5))

(defun sv--motion (sv now epoch)
  (let ((switch-at (getf sv :switch-at))
        (fade (getf sv :voice-fade))
        (since (getf sv :voice-since))
        (sample-at (getf sv :voice-sample-at))
        (on (getf sv :voice-on)))
    (list :switch (sv--since switch-at now 2.0d0 epoch)
          :sw-dir-x (coerce (or (getf sv :sw-dir-x) 0.0d0) 'double-float)
          :sw-dir-y (coerce (or (getf sv :sw-dir-y) 0.0d0) 'double-float)
          :on (if on 1.0d0 0.0d0)
          :since (if since (coerce (- since epoch) 'double-float) -1.0d5)
          :fade (sv--since fade now 0.65d0 epoch)
          :prev (coerce (or (getf sv :voice-prev) 0.0d0) 'double-float)
          :curr (coerce (or (getf sv :voice-curr) 0.0d0) 'double-float)
          :swell-prev (coerce (or (getf sv :voice-swell-prev) 0.0d0) 'double-float)
          :swell (coerce (or (getf sv :voice-swell) 0.0d0) 'double-float)
          :sample-at (if sample-at (coerce (- sample-at epoch) 'double-float) -1.0d5)
          :sample-dt (coerce (or (getf sv :voice-sample-dt) 0.036d0) 'double-float)
          :hist (or (getf sv :voice-hist) (sv--zeros +sv--hist-len+))
          :day (sv--day-data sv now epoch))))

(defun sv--voice-scalars (motion)
  (list (getf motion :on)
        (getf motion :since)
        (getf motion :fade)
        (getf motion :prev)
        (getf motion :curr)
        (getf motion :swell-prev)
        (getf motion :swell)
        (getf motion :sample-at)
        (getf motion :sample-dt)))

(defun sv--pct (value)
  (max 0.0d0 (min 100.0d0 (coerce (or value 0) 'double-float))))

(defun sv--gib (mib)
  (if (realp mib) (format nil "~,1FG" (/ (coerce mib 'double-float) 1024.0d0)) "--G"))

(defun sv--has-gpu-p (state)
  (let ((gpu (getf state :gpu)))
    (and (getf gpu :percent) (< (or (getf gpu :failures) 0) 3))))

(defun sv--readings (state)
  (let* ((meter (getf state :rail-meter))
         (gpu (getf state :gpu))
         (has-gpu (sv--has-gpu-p state))
         (cpu (sv--pct (or (getf meter :cpu) (getf (getf state :cpu) :percent))))
         (mem (sv--pct (or (getf meter :memory) (getf (getf state :memory) :percent))))
         (total (or (getf gpu :total) 0))
         (used (or (getf meter :vram-used) (getf gpu :used) 0)))
    (list (list "CPU" cpu (format nil "~D%" (round cpu)) :cyan)
          (list "MEM" mem (format nil "~D%" (round mem)) :cyan)
          (when has-gpu
            (let ((load (sv--pct (or (getf meter :gpu) (getf gpu :percent)))))
              (list "GPU" load (format nil "~D%" (round load)) :cyan)))
          (when has-gpu
            (list "VRM"
                  (sv--pct (or (getf meter :vram) (if (plusp total) (/ (* 100.0d0 used) total) 0)))
                  (sv--gib used)
                  :crimson)))))

(defun sv--gap (width)
  (ui :rect :width width :height 1))

(defun sv--sliver (percent accent width)
  (ui :row :width width :height 3 :radius 1.5d0 :background (sv--c :cyan-dim) :align :center :justify :start
      :children (list (ui :rect :width (max 4 (round (* width (max 0.06d0 (/ percent 100.0d0)))))
                          :height 3 :radius 1.5d0 :background (sv--c accent)))))

(defun sv--metric (reading)
  (if reading
      (destructuring-bind (label percent value accent) reading
        (ui :column :width 88 :height 30 :align :center :justify :center :gap 4
            :children (list (ui :row :align :center :justify :center :gap 6
                                :children (list (sv--text label (sv--c :label) 10 +sv--sans+)
                                                (sv--text value (sv--c :ink) 12 +sv--mono-medium+)))
                            (sv--sliver percent accent 74))))
      (sv--gap 88)))

(defun sv--bead-box (hot gap children)
  (ui :column :width +sv--bead-w+ :height +sv--bead-h+ :radius 8
      :border 1.0d0 :border-color (sv--c (if hot :plate-border-hot :plate-border))
      :background (sv--c (if hot :plate-hot :plate))
      :align :center :justify :center :gap gap
      :children children))

(defun sv--bead-clock (hot)
  (sv--bead-box hot 2
                (list (sv--text (clock-text "%H") (sv--c :ink) 15 +sv--mono-medium+)
                      (ui :rect :width 20 :height 1 :background (sv--c :hairline))
                      (sv--text (clock-text "%M") (sv--c :ink) 15 +sv--mono-medium+))))

(defun sv--bead-metric (reading hot)
  (destructuring-bind (label percent value accent) reading
    (sv--bead-box hot 3
                  (list (sv--text label (sv--c :label) 10 +sv--sans+)
                        (sv--text value (sv--c :ink) 12 +sv--mono-medium+)
                        (sv--sliver percent accent 32)))))

(defun sv--bead-date (hot)
  (sv--bead-box hot 3
                (list (sv--text (string-upcase (clock-text "%a")) (sv--c :label) 10 +sv--sans+)
                      (sv--text (string-upcase (clock-text "%d %b")) (sv--c :date) 10 +sv--mono-medium+))))

(defun sv--chevron ()
  (ui :shape :width 14 :height 6 :points '(0 0 7 6 14 0 7 3) :background (sv--c :crimson)))

(defun sv--diamond ()
  (ui :shape :width 8 :height 8 :points '(4 0 8 4 4 8 0 4) :background (sv--c :emerald)))

(defun sv--clock ()
  (ui :column :width 244 :height 30 :align :center :justify :center :gap 4
      :children (list (ui :row :align :center :justify :center :gap 11
                          :children (list (sv--text (clock-text "%H:%M") (sv--c :ink) 14 +sv--mono-medium+)
                                          (sv--chevron)
                                          (sv--text (string-upcase (clock-text "%a %d %b"))
                                                    (sv--c :date) 12 +sv--mono-medium+)))
                      (ui :rect :width 200 :height 1 :background (sv--c :hairline)))))

(defun sv--bolo (hot)
  (ui :row :width 64 :height 30 :align :center :justify :start :gap 6
      :children (if hot
                    (list (sv--diamond) (sv--text "BOLO" (sv--c :emerald) 10 +sv--sans+))
                    (list (sv--gap 1)))))

(defparameter +sv--hud-width+ 944)

(defun sv--hud (state hot)
  (let ((readings (sv--readings state)))
    (ui :row :width +sv--hud-width+ :height 34 :radius 9
        :border 1.0d0 :border-color (sv--c (if hot :plate-border-hot :plate-border))
        :background (sv--c (if hot :plate-hot :plate))
        :align :center :justify :center :gap 10
        :children (list (sv--gap 64)
                        (sv--metric (nth 0 readings))
                        (sv--metric (nth 1 readings))
                        (sv--gap 16)
                        (sv--clock)
                        (sv--gap 16)
                        (sv--metric (nth 2 readings))
                        (sv--metric (nth 3 readings))
                        (sv--bolo hot)))))

(defun sv--hud-column (state hot)
  (let ((readings (remove nil (sv--readings state))))
    (ui :column :align :center :justify :center :gap 12
        :children (append (list (sv--bead-clock hot))
                          (mapcar (lambda (r) (sv--bead-metric r hot)) readings)
                          (list (sv--bead-date hot))
                          (when hot (list (sv--diamond)))))))

(defun sv--bead-offsets (has-gpu)
  (let* ((half-core (/ +sv--core-gap+ 2.0d0))
         (half-b (/ +sv--bead-h+ 2.0d0))
         (step (+ +sv--bead-h+ +sv--bead-gap+))
         (o1 (+ half-core +sv--bead-gap+ half-b))
         (o2 (+ o1 step))
         (o3 (+ o2 step)))
    (if has-gpu
        (list (- o3) (- o2) (- o1) o1 o2 o3)
        (list (- o2) (- o1) o1 o2))))

(defun sv--bead-ys (seam has-gpu oy)
  (let ((offsets (and seam (sv--bead-offsets has-gpu)))
        (mid (and seam (- (+ (getf seam :y) (/ (getf seam :height) 2.0d0)) oy))))
    (loop for i below 6
          for off = (and offsets (nth i offsets))
          collect (if off
                      (coerce (+ mid (* off *rail--scale*)) 'double-float)
                      -1.0d5))))

(defun sv--seam-surface (context snapshot seam hot)
  (let* ((output (getf context :output))
         (state (getf context :state))
         (readings (sv--readings state))
         (has-gpu (sv--has-gpu-p state))
         (columns (state-value snapshot :deck-columns))
         (deck-label (if (getf columns :right)
                         (format nil "L~D·R~D" (length (getf columns :left)) (length (getf columns :right)))
                         (format nil "ZEN·~D" (max 1 (length (getf columns :left))))))
         (w (max +sv--bead-w+ (round (rail--design (getf seam :width)))))
         (h (round (rail--design (getf seam :height))))
         (cx (+ (getf seam :x) (floor (getf seam :width) 2)))
         (x0 (- cx (round (* w *rail--scale*) 2)))
         (above (if has-gpu
                    (list (sv--bead-clock hot)
                          (sv--bead-metric (nth 0 readings) hot)
                          (sv--bead-metric (nth 1 readings) hot))
                    (list (sv--bead-clock hot)
                          (sv--bead-metric (nth 0 readings) hot))))
         (below (if has-gpu
                    (list (sv--bead-metric (nth 2 readings) hot)
                          (sv--bead-metric (nth 3 readings) hot)
                          (sv--bead-date hot))
                    (list (sv--bead-metric (nth 1 readings) hot)
                          (sv--bead-date hot))))
         (center-col
           (ui :column :width w :height h :align :center :justify :center :gap +sv--bead-gap+
               :children (append above
                                 (list (ui :rect :width 1 :height +sv--core-gap+))
                                 below)))
         (deck-pill
           (ui :row :radius 6 :border 1.0d0
               :border-color (sv--c (if hot :plate-border-hot :plate-border))
               :background (sv--c :plate)
               :padding '(2 6 2 6) :align :center :justify :center
               :children (list (sv--text deck-label (sv--c :deck) 10 +sv--mono-medium+))))
         (deck-row
           (ui :column :width w :height h :align :center :justify :end :padding '(0 0 6 0)
               :children (list deck-pill))))
    (shell-surface
     :spiral-v2-seam
     (ui :stack :width w :height h :children (list center-col deck-row))
     :output (getf output :name) :anchors '(:top :left)
     :margin (rail--surface-margin output x0 (getf seam :y))
     :width w :height h
     :layer (or (getf context :layer) :top) :background (sv--c :clear) :click-through t)))

(defun sv--strip-box (strip)
  (let* ((cx (+ (getf strip :x) (/ (getf strip :width) 2)))
         (half (/ (* (min (rail--design (getf strip :width)) +sv--hud-width+) *rail--scale*) 2)))
    (list (coerce (- cx half) 'double-float)
          (coerce (getf strip :y) 'double-float)
          (coerce (+ cx half) 'double-float)
          (coerce (+ (getf strip :y) (getf strip :height)) 'double-float))))

(defun sv--clear-box (box dx dy)
  (if box
      (destructuring-bind (x0 y0 x1 y1) box
        (list (- x0 dx) (- y0 dy) (- x1 dx) (- y1 dy)))
      (list -1.0d5 -1.0d5 -1.0d5 -1.0d5)))

(defun sv--bar-surface (context strip hot)
  (let* ((output (getf context :output))
         (state (getf context :state))
         (w (rail--design (getf strip :width)))
         (h (rail--design (getf strip :height))))
    (shell-surface
     (intern (format nil "SPIRAL-V2-BAR-~A" (string-upcase (symbol-name (getf strip :place)))) :keyword)
     (if (eq (getf strip :axis) :x)
         (ui :row :width w :height h :align :center :justify :center
             :children (list (sv--hud state hot)))
         (ui :column :width w :height h :align :center :justify :center
             :children (list (sv--hud-column state hot))))
     :output (getf output :name)
     :anchors (if (getf strip :edge) (list (getf strip :edge)) '(:top :left))
     :width w :height h
     :margin (if (getf strip :edge) 0 (rail--surface-margin output (getf strip :x) (getf strip :y)))
     :exclusive-zone (getf strip :zone 0)
     :layer (or (getf context :layer) :top) :background (sv--c :clear) :click-through t)))

(defun sv--crest-rect (rect output)
  (if (sv--rect-on-output-p rect output)
      rect
      (list -1.0d5 -1.0d5 -1.0d5 -1.0d5)))

(defun sv--local-rect (rect output)
  (if (and rect (= (length rect) 4))
      (let* ((ox (coerce (getf output :x) 'double-float))
             (oy (coerce (getf output :y) 'double-float))
             (w (coerce (getf output :width) 'double-float))
             (h (coerce (getf output :height) 'double-float))
             (x0 (- (first rect) ox))
             (y0 (- (second rect) oy))
             (x1 (- (third rect) ox))
             (y1 (- (fourth rect) oy)))
        (if (and (< x0 w) (> x1 0.0d0) (< y0 h) (> y1 0.0d0))
            (list x0 y0 x1 y1)
            (list -1.0d5 -1.0d5 -1.0d5 -1.0d5)))
      (list -1.0d5 -1.0d5 -1.0d5 -1.0d5)))

(defun sv--bg-surface (look sv motion context key-id seam-active)
  (let* ((output (getf context :output))
         (state (getf context :state))
         (seam (and seam-active (getf context :seam)))
         (has-gpu (sv--has-gpu-p state))
         (ox (getf output :x))
         (oy (getf output :y))
         (bead-count (if seam (if has-gpu 6.0d0 4.0d0) 0.0d0)))
    (shell-surface
     :spiral-v2-bg
     (ui :stack)
     :output (getf output :name)
     :anchors '(:top :left)
     :width (getf output :width)
     :height (getf output :height)
     :layer :background
     :click-through t
     :background (list :shader (getf look :bg-shader)
                       :data (append (list (getf motion :switch))
                                     (sv--voice-scalars motion)
                                     (list (if seam 1.0d0 0.0d0)
                                           (if seam (coerce (- (+ (getf seam :x) (/ (getf seam :width) 2.0d0)) ox) 'double-float) 0.0d0)
                                           (if seam (coerce (- (+ (getf seam :y) (/ (getf seam :height) 2.0d0)) oy) 'double-float) 0.0d0)
                                           (if seam (coerce (- (getf seam :y) oy) 'double-float) 0.0d0)
                                           (if seam (coerce (- (+ (getf seam :y) (getf seam :height)) oy) 'double-float) 0.0d0)
                                           (coerce *rail--scale* 'double-float)
                                           bead-count)
                                     (sv--bead-ys seam has-gpu oy)
                                     (sv--local-rect (getf sv :prev-rect) output)
                                     (list (getf motion :sw-dir-x)
                                           (getf motion :sw-dir-y))
                                     (getf motion :hist)
                                     (getf motion :day))
                       :windows (when key-id (list key-id))
                       :clock (getf context :epoch)
                       :opaque t))))

(defun sv--flow-surface (look sv motion context carried key-id seam-active clear)
  (let* ((output (getf context :output))
         (state (getf context :state))
         (snapshot (getf context :snapshot))
         (seam (and seam-active (getf context :seam)))
         (has-gpu (sv--has-gpu-p state))
         (prev-id (getf sv :prev-id))
         (shown (loop for entry in carried
                      for id = (getf entry :id)
                      for box = (rail--layout-entry snapshot id)
                      when (and box (getf box :visible)) collect id))
         (ids (remove-duplicates (remove nil (append (list key-id prev-id) shown)) :from-end t))
         (win-ids (subseq ids 0 (min 8 (length ids))))
         (bead-count (if seam (if has-gpu 6.0d0 4.0d0) 0.0d0)))
    (shell-surface
     :spiral-v2-flow
     (ui :stack)
     :output (getf output :name)
     :anchors '(:top :left)
     :width (getf output :width)
     :height (getf output :height)
     :layer (or (getf context :layer) :top)
     :click-through t
     :background (list :shader (getf look :flow-shader)
                       :data (append (list (coerce (getf output :x) 'double-float)
                                           (coerce (getf output :y) 'double-float)
                                           (coerce (or (and key-id (position key-id win-ids)) -1) 'double-float)
                                           (coerce (or (and prev-id (position prev-id win-ids)) -1) 'double-float)
                                           (getf motion :switch))
                                     (sv--voice-scalars motion)
                                     (list (if seam 1.0d0 0.0d0)
                                           (if seam (coerce (+ (getf seam :x) (/ (getf seam :width) 2.0d0)) 'double-float) 0.0d0)
                                           (if seam (coerce (+ (getf seam :y) (/ (getf seam :height) 2.0d0)) 'double-float) 0.0d0)
                                           (coerce *rail--scale* 'double-float)
                                           bead-count)
                                     (sv--bead-ys seam has-gpu 0)
                                     (sv--clear-box clear 0 0)
                                     (list (getf motion :sw-dir-x)
                                           (getf motion :sw-dir-y))
                                     (getf motion :hist)
                                     (sv--crest-rect (sv--rect (rail--layout-entry snapshot key-id)) output)
                                     (sv--crest-rect (getf sv :prev-rect) output)
                                     (getf motion :day))
                       :windows win-ids
                       :clock (getf context :epoch)
                       :reach 260))))

(defun rail-spiral-v2-refined--draw (look context)
  (destructuring-bind (&key output snapshot state carried key seam strips now epoch voice levels &allow-other-keys)
      context
    (let* ((sv (sv--store state))
           (eff-carried (or carried (rail--windows-on snapshot output)))
           (focus-id (context snapshot :focus))
           (key-id (or (and key (getf key :id))
                       (and focus-id
                            (find focus-id eff-carried :key (lambda (entry) (getf entry :id)))
                            focus-id)))
           (bars (remove seam strips))
           (seam-active (and seam (null bars)))
           (hot (and voice t)))
      (sv--track-focus sv snapshot output key-id now)
      (sv--track-voice sv voice levels now)
      (sv--track-day sv now)
      (let* ((motion (sv--motion sv now epoch))
             (bar (find :x bars :key (lambda (strip) (getf strip :axis))))
             (clear (and bar (sv--strip-box bar))))
        (append
         (list (sv--bg-surface look sv motion context key-id seam-active))
         (loop for entry in eff-carried
               for id = (getf entry :id)
               collect (window-properties id
                                          :radius 0
                                          :blur nil
                                          :tint (if (eql id key-id) (sv--c :clear) (sv--c :dim))
                                          :border (list :focused (sv--c :clear) :unfocused (sv--c :clear))))
         (list (sv--flow-surface look sv motion context eff-carried key-id seam-active clear))
         (when seam-active
           (list (sv--seam-surface context snapshot seam hot)))
         (loop for strip in bars
               collect (sv--bar-surface context strip hot)))))))

(defparameter +rail-spiral-v2-refined+
  (list :draw #'rail-spiral-v2-refined--draw
        :backdrop t
        :settle 0.36d0
        :strip-height 40
        :radius 0
        :frame (list :edge 24 :title 0 :seam 72)))

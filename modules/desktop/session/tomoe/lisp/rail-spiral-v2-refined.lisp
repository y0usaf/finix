(in-package #:tomoe-user)

(defparameter +sv--ink+
  (list :ink "#ECF4FFE8"
        :label "#76B2CED2"
        :date "#A8C6E0D7"
        :cyan "#36EEDEEB"
        :cyan-dim "#2E768669"
        :hairline "#36EEDE82"
        :crimson "#FF3A5CF5"
        :emerald "#44F4B2F5"
        :deck "#8AACCE9B"
        :clear "#00000000"
        :dim "#05060C30"))

(defparameter +sv--mono+ "IBM Plex Mono")
(defparameter +sv--mono-medium+ "IBM Plex Mono Medium")
(defparameter +sv--sans+ "IBM Plex Sans SemiBold")

(defun sv--c (key)
  (getf +sv--ink+ key))

(defun sv--text (text color size font)
  (ui :text :text text :color color :size size :line-height (round (* size 1.25d0)) :font font))

(defun sv--store (state)
  (or (getf (getf state :rail-memo) :sv-box)
      (setf (getf (getf state :rail-memo) :sv-box)
            (list :focus-id nil :focus-rect nil :prev-id nil :prev-rect nil :switch-at nil
                  :voice-on nil :voice-since nil :voice-fade nil :voice-level 0.0d0))))

(defun sv--rect (box)
  (when (and box (realp (getf box :x)) (realp (getf box :y))
             (realp (getf box :width)) (realp (getf box :height)))
    (let ((x (coerce (getf box :x) 'double-float))
          (y (coerce (getf box :y) 'double-float)))
      (list x y
            (+ x (coerce (getf box :width) 'double-float))
            (+ y (coerce (getf box :height) 'double-float))))))

(defun sv--track-focus (sv snapshot key-id now)
  (let ((cur (getf sv :focus-id))
        (rect (sv--rect (rail--layout-entry snapshot key-id))))
    (cond ((and key-id (not (eql key-id cur)))
           (setf (getf sv :prev-id) cur
                 (getf sv :prev-rect) (or (sv--rect (rail--layout-entry snapshot cur))
                                          (getf sv :focus-rect))
                 (getf sv :focus-id) key-id
                 (getf sv :focus-rect) rect
                 (getf sv :switch-at) (and cur now)))
          (rect (setf (getf sv :focus-rect) rect)))))

(defun sv--track-voice (sv voice levels now)
  (let ((level (if (and levels (realp (first levels)))
                   (max 0.0d0 (min 1.0d0 (coerce (first levels) 'double-float)))
                   0.0d0)))
    (cond (voice
           (unless (getf sv :voice-on)
             (setf (getf sv :voice-since) now))
           (setf (getf sv :voice-on) t
                 (getf sv :voice-fade) nil
                 (getf sv :voice-level) level))
          ((getf sv :voice-on)
           (setf (getf sv :voice-on) nil
                 (getf sv :voice-fade) now)))))

(defun sv--since (at now span epoch)
  (if (and at (< (- now at) span)) (coerce (- at epoch) 'double-float) -1.0d5))

(defun sv--motion (sv now epoch)
  (let ((switch-at (getf sv :switch-at))
        (fade (getf sv :voice-fade))
        (on (getf sv :voice-on)))
    (list :switch (sv--since switch-at now 0.40d0 epoch)
          :on (if on 1.0d0 0.0d0)
          :since (if (getf sv :voice-since) (coerce (- (getf sv :voice-since) epoch) 'double-float) -1.0d5)
          :fade (sv--since fade now 0.9d0 epoch)
          :level (coerce (getf sv :voice-level) 'double-float))))

(defun sv--pct (value)
  (max 0.0d0 (min 100.0d0 (coerce (or value 0) 'double-float))))

(defun sv--gib (mib)
  (if (realp mib) (format nil "~,1FG" (/ (coerce mib 'double-float) 1024.0d0)) "--G"))

(defun sv--readings (state)
  (let* ((meter (getf state :rail-meter))
         (gpu (getf state :gpu))
         (has-gpu (and (getf gpu :percent) (< (or (getf gpu :failures) 0) 3)))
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
  (ui :row :width width :height 2 :background (sv--c :cyan-dim) :align :center :justify :start
      :children (list (ui :rect :width (max 3 (round (* width (max 0.04d0 (/ percent 100.0d0)))))
                          :height 2 :background (sv--c accent)))))

(defun sv--metric (reading)
  (if reading
      (destructuring-bind (label percent value accent) reading
        (ui :column :width 84 :height 30 :align :center :justify :center :gap 4
            :children (list (ui :row :align :center :justify :center :gap 6
                                :children (list (sv--text label (sv--c :label) 10 +sv--sans+)
                                                (sv--text value (sv--c :ink) 12 +sv--mono-medium+)))
                            (sv--sliver percent accent 72))))
      (sv--gap 84)))

(defun sv--metric-cell (reading)
  (destructuring-bind (label percent value accent) reading
    (ui :column :align :center :gap 3
        :children (list (sv--text label (sv--c :label) 10 +sv--sans+)
                        (sv--text value (sv--c :ink) 11 +sv--mono-medium+)
                        (sv--sliver percent accent 28)))))

(defun sv--chevron ()
  (ui :shape :width 14 :height 6 :points '(0 0 7 6 14 0 7 3) :background (sv--c :crimson)))

(defun sv--diamond ()
  (ui :shape :width 8 :height 8 :points '(4 0 8 4 4 8 0 4) :background (sv--c :emerald)))

(defun sv--clock ()
  (ui :column :width 236 :height 30 :align :center :justify :center :gap 5
      :children (list (ui :row :align :center :justify :center :gap 11
                          :children (list (sv--text (clock-text "%H:%M") (sv--c :ink) 14 +sv--mono-medium+)
                                          (sv--chevron)
                                          (sv--text (string-upcase (clock-text "%a %d %b"))
                                                    (sv--c :date) 12 +sv--mono+)))
                      (ui :rect :width 196 :height 1 :background (sv--c :hairline)))))

(defun sv--bolo (hot)
  (ui :row :width 64 :height 30 :align :center :justify :start :gap 6
      :children (if hot
                    (list (sv--diamond) (sv--text "BOLO" (sv--c :emerald) 10 +sv--sans+))
                    (list (sv--gap 1)))))

(defparameter +sv--hud-width+ 920)

(defun sv--hud (state hot)
  (let ((readings (sv--readings state)))
    (ui :row :width +sv--hud-width+ :height 34 :align :center :justify :center :gap 10
        :children (list (sv--gap 64)
                        (sv--metric (nth 0 readings))
                        (sv--metric (nth 1 readings))
                        (sv--gap 18)
                        (sv--clock)
                        (sv--gap 18)
                        (sv--metric (nth 2 readings))
                        (sv--metric (nth 3 readings))
                        (sv--bolo hot)))))

(defun sv--hud-column (state hot)
  (let ((readings (remove nil (sv--readings state))))
    (ui :column :align :center :justify :center :gap 12
        :children (append (list (sv--text (clock-text "%H") (sv--c :ink) 14 +sv--mono-medium+)
                                (sv--text (clock-text "%M") (sv--c :ink) 14 +sv--mono-medium+)
                                (sv--chevron)
                                (sv--text (string-upcase (clock-text "%d %b")) (sv--c :date) 11 +sv--mono+))
                          (mapcar #'sv--metric-cell readings)
                          (when hot (list (sv--diamond)))))))

(defparameter +sv--sky-height+ 56)

(defun sv--sky-place (output seam)
  (let* ((ox (getf output :x))
         (ow (rail--design (getf output :width)))
         (cx (rail--design (- (+ (getf seam :x) (floor (getf seam :width) 2)) ox)))
         (w (min ow +sv--hud-width+))
         (left (max 0 (min (- ow w) (round (- cx (/ w 2))))))
         (x0 (+ ox (* left *rail--scale*)))
         (y0 (getf output :y)))
    (list :left left :width w
          :box (list (coerce x0 'double-float)
                     (coerce y0 'double-float)
                     (coerce (+ x0 (* w *rail--scale*)) 'double-float)
                     (coerce (+ y0 (* +sv--sky-height+ *rail--scale*)) 'double-float)))))

(defun sv--strip-box (strip)
  (let* ((cx (+ (getf strip :x) (/ (getf strip :width) 2)))
         (half (/ (* (min (rail--design (getf strip :width)) +sv--hud-width+) *rail--scale*) 2)))
    (list (coerce (- cx half) 'double-float)
          (coerce (getf strip :y) 'double-float)
          (coerce (+ cx half) 'double-float)
          (coerce (+ (getf strip :y) (getf strip :height)) 'double-float))))

(defun sv--sky-box (box dx dy)
  (if box
      (destructuring-bind (x0 y0 x1 y1) box
        (list (- x0 dx) (- y0 dy) (- x1 dx) (- y1 dy)))
      (list -1.0d5 -1.0d5 -1.0d5 -1.0d5)))

(defun sv--sky-surface (context sky hot)
  (let* ((output (getf context :output))
         (w (getf sky :width))
         (left (getf sky :left)))
    (shell-surface
     :spiral-v2-sky
     (ui :row :width w :height +sv--sky-height+ :align :center :justify :center
         :children (list (sv--hud (getf context :state) hot)))
     :output (getf output :name) :anchors '(:top :left)
     :margin (list 0 0 0 left)
     :width w :height +sv--sky-height+
     :layer (or (getf context :layer) :top) :background (sv--c :clear) :click-through t)))

(defun sv--deck-surface (context snapshot seam)
  (let* ((output (getf context :output))
         (columns (state-value snapshot :deck-columns))
         (label (if (getf columns :right)
                    (format nil "L~D·R~D" (length (getf columns :left)) (length (getf columns :right)))
                    (format nil "ZEN·~D" (max 1 (length (getf columns :left))))))
         (w (max 48 (round (rail--design (getf seam :width)))))
         (cx (+ (getf seam :x) (floor (getf seam :width) 2)))
         (bottom (+ (getf seam :y) (getf seam :height))))
    (shell-surface
     :spiral-v2-deck
     (ui :row :width w :height 18 :align :center :justify :center
         :children (list (sv--text label (sv--c :deck) 10 +sv--mono+)))
     :output (getf output :name) :anchors '(:top :left)
     :margin (rail--surface-margin output (- cx (round (* w *rail--scale*) 2)) (- bottom (round (* 18 *rail--scale*))))
     :width w :height 18
     :layer (or (getf context :layer) :top) :background (sv--c :clear) :click-through t)))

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

(defun sv--bg-surface (look sv motion context key-id clear)
  (let* ((output (getf context :output))
         (snapshot (getf context :snapshot))
         (seam (getf context :seam))
         (columns (state-value snapshot :deck-columns))
         (left (getf columns :left))
         (right (getf columns :right))
         (side (cond ((member key-id left) -1.0d0) ((member key-id right) 1.0d0) (t 0.0d0)))
         (index (or (position key-id left) (position key-id right) 0))
         (ox (getf output :x))
         (oy (getf output :y)))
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
                       :data (append (list (getf motion :switch)
                                           (getf motion :on)
                                           (getf motion :since)
                                           (getf motion :fade)
                                           (getf motion :level)
                                           (if seam 1.0d0 0.0d0)
                                           (if seam (coerce (- (+ (getf seam :x) (/ (getf seam :width) 2)) ox) 'double-float) 0.0d0)
                                           (if seam (coerce (- (+ (getf seam :y) (/ (getf seam :height) 2)) oy) 'double-float) 0.0d0)
                                           (coerce (length left) 'double-float)
                                           (coerce (length right) 'double-float)
                                           side
                                           (coerce index 'double-float)
                                           (if seam (coerce (/ (getf seam :height) 2) 'double-float) 0.0d0))
                                     (sv--sky-box clear ox oy)
                                     (sv--local-rect (getf sv :prev-rect) output))
                       :windows (when key-id (list key-id))
                       :clock (getf context :epoch)
                       :opaque t))))

(defun sv--flow-surface (look sv motion context key-id clear)
  (let* ((output (getf context :output))
         (snapshot (getf context :snapshot))
         (prev-id (getf sv :prev-id))
         (shown (loop for entry in (getf context :carried)
                      for id = (getf entry :id)
                      for box = (rail--layout-entry snapshot id)
                      when (and box (getf box :visible)) collect id))
         (ids (remove-duplicates (remove nil (append (list key-id prev-id) shown)) :from-end t))
         (win-ids (subseq ids 0 (min 8 (length ids))))
         (prev-rect (or (getf sv :prev-rect) (list -1.0d5 -1.0d5 -1.0d5 -1.0d5))))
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
                                           (getf motion :switch)
                                           (getf motion :on)
                                           (getf motion :since)
                                           (getf motion :fade)
                                           (getf motion :level))
                                     prev-rect
                                     (sv--sky-box clear 0 0))
                       :windows win-ids
                       :clock (getf context :epoch)
                       :reach 200))))

(defun rail-spiral-v2-refined--draw (look context)
  (destructuring-bind (&key output snapshot state carried key seam strips now epoch voice levels &allow-other-keys)
      context
    (let* ((sv (sv--store state))
           (key-id (and key (getf key :id)))
           (bars (remove seam strips))
           (hot (and voice t)))
      (sv--track-focus sv snapshot key-id now)
      (sv--track-voice sv voice levels now)
      (let* ((motion (sv--motion sv now epoch))
             (sky (and seam (null bars) (sv--sky-place output seam)))
             (bar (find :x bars :key (lambda (strip) (getf strip :axis))))
             (clear (cond (sky (getf sky :box)) (bar (sv--strip-box bar)))))
        (append
         (list (sv--bg-surface look sv motion context key-id clear))
         (loop for entry in carried
               for id = (getf entry :id)
               collect (window-properties id
                                          :radius 0
                                          :blur nil
                                          :tint (if (eql id key-id) (sv--c :clear) (sv--c :dim))
                                          :border (list :focused (sv--c :clear) :unfocused (sv--c :clear))))
         (list (sv--flow-surface look sv motion context key-id clear))
         (when sky
           (list (sv--sky-surface context sky hot)))
         (when seam
           (list (sv--deck-surface context snapshot seam)))
         (loop for strip in bars
               collect (sv--bar-surface context strip hot)))))))

(defparameter +rail-spiral-v2-refined+
  (list :draw #'rail-spiral-v2-refined--draw
        :backdrop t
        :settle 0.24d0
        :strip-height 40
        :radius 0
        :notification-mode :dark
        :frame (list :edge 24 :title 36 :seam 72)))

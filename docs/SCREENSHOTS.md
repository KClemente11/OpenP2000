# Screenshots

None of these were taken in the car. The unit's screens come from the UI
simulator at the unit's resolution (1280x480); the web interface shots come
from the web interface running on my Mac against a mock unit
(`kernel-boot/k612/webui/run-mock.sh`), so the values shown are made up. What
works on the car is in [STATUS.md](STATUS.md).

## The unit's screen

| Home | Media |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/4-no-maker-marks/home.png" width="420" alt="Home screen with CarPlay, Media and Settings tiles"> | <img src="../kernel-boot/k612/research/screens-openp2000/4-no-maker-marks/home-media.png" width="420" alt="Home screen with media playing"> |

| Settings | Audio settings |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/6-simpler-settings/settings.png" width="420" alt="Settings menu"> | <img src="images/ui-settings-audio.png" width="420" alt="Audio settings: Equalizer and Call quality (before build r6)"> |

| Equalizer | Call quality (removed in build r6) |
| --- | --- |
| <img src="images/ui-equalizer.png" width="420" alt="16-band graphic equalizer, 600 Hz band selected"> | <img src="images/ui-call-quality.png" width="420" alt="Call quality settings"> |

The equalizer title says "preview, sending is off" because the simulator has
no MCU to send to. On the unit the same page drives the DSP.

| Car settings | CarPlay settings |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/7-all-car-settings/car.png" width="420" alt="Car settings"> | <img src="../kernel-boot/k612/research/screens-openp2000/6-simpler-settings/settings-carplay.png" width="420" alt="CarPlay settings"> |

| Reverse view, straight | Reverse view, turning with sensors |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/4-no-maker-marks/reverse-straight.png" width="420" alt="Reverse view with straight guide lines"> | <img src="../kernel-boot/k612/research/screens-openp2000/4-no-maker-marks/reverse-right-20-front-rear.png" width="420" alt="Reverse view turning right with front and rear parking sensors"> |

## Web interface

Switched on from Settings on the unit, then opened on the phone at
`http://openp2000.local` and paired with the code the unit shows.

| Overview | Equalizer |
| --- | --- |
| <img src="images/web-overview.png" width="300" alt="Web interface overview: kernel, root, CPU, memory"> | <img src="images/web-equalizer.png" width="300" alt="Web interface equalizer: curve and band table"> |

The web equalizer is the same equalizer as the one on the screen: a change
made in one shows in the other.

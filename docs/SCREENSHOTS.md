# Screenshots

None of these were taken in the car. The unit's screens come from the UI
simulator at the unit's resolution (1280x480); the web interface shots come
from the web interface running on my Mac against a mock unit
(`kernel-boot/k612/webui/run-mock.sh`), so the values shown are made up. What
works on the car is in [STATUS.md](STATUS.md).

## The unit's screen

The Amber interface of release 0.4.0-alpha, made for the iDrive knob: a
vertical menu on the left and a preview of the selected item on the right.
The album art is a test image.

| Home | Home, Media selected |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/home.png" width="420" alt="Home screen: CarPlay, Media and Settings, the phone's state and a mountain landscape"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/artwork-home.png" width="420" alt="Home screen with Media selected, showing what is playing with its album art"> |

| CarPlay, no phone yet | Media |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/projection-disconnected.png" width="420" alt="CarPlay page waiting for an iPhone"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/artwork-media.png" width="420" alt="Media player with album art, title, artist and controls"> |

| Settings | Audio |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/settings.png" width="420" alt="Settings menu with a preview picture"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/settings-audio.png" width="420" alt="Audio settings with a loudspeaker picture"> |

| Equalizer | Equalizer presets |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/dsp-eq-touch.png" width="420" alt="16-band graphic equalizer, 600 Hz band selected"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/dsp-eq-presets.png" width="420" alt="Equalizer preset list with a preview of the selected preset's curve"> |

The equalizer title says "preview, sending is off" because the simulator has
no MCU to send to. On the unit the same page drives the DSP.

| Car settings | Reverse camera |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/settings-car.png" width="420" alt="Car settings: reverse gear, cameras, guide lines"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/amber-reverse-camera.png" width="420" alt="Reverse camera choice with a picture of the car's rear"> |

| CarPlay settings | Phone appearance |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/settings-carplay.png" width="420" alt="CarPlay settings: auto connect, appearance and volumes"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/amber-phone-appearance.png" width="420" alt="Phone appearance choice: auto, day or night"> |

| Volume | System |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/amber-music-volume.png" width="420" alt="Music volume at 100 %"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/settings-system.png" width="420" alt="System settings with the OpenP2000 ring"> |

| Devices | First-start setup |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/settings-devices.png" width="420" alt="Devices page, no paired devices"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/setup-welcome.png" width="420" alt="First-start setup, step 1: welcome and safety notes"> |

| Setup: Wi-Fi country | Reverse view, straight |
| --- | --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/setup-country-us.png" width="420" alt="First-start setup, step 2: the country sets the Wi-Fi band"> | <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/reverse-straight.png" width="420" alt="Reverse view with straight guide lines and parking sensors"> |

| Reverse view, turning with sensors |
| --- |
| <img src="../kernel-boot/k612/research/screens-openp2000/8-amber/reverse-right-20-front-rear.png" width="420" alt="Reverse view turning right with front and rear parking sensors"> |

## Web interface

Switched on from Settings on the unit, then opened on the phone at
`http://openp2000.local` and paired with the code the unit shows.

| Overview | Equalizer |
| --- | --- |
| <img src="images/web-overview.png" width="300" alt="Web interface overview: kernel, root, CPU, memory"> | <img src="images/web-equalizer.png" width="300" alt="Web interface equalizer: curve and band table"> |

The web equalizer is the same equalizer as the one on the screen: a change
made in one shows in the other.

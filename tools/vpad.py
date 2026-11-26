# Virtual Xbox 360 pad over uinput, driven through a FIFO.
# Start: python3 vpad.py &   Then: echo "a" > /tmp/vpad   (commands below)
#   a b x y lb rb back start ls rs up down left right  -> tap button / d-pad
#   hold:<btn>:<sec>        -> hold a button
#   dhold:<dir>:<sec>       -> hold a d-pad direction
#   stick:<l|r>:<x>:<y>:<sec> -> move a stick (-1..1) for sec seconds
#   trig:<l|r>:<0..1>:<sec>
#   key:<enter|space|esc|backspace>:<sec> -> a keyboard key (a second uinput device; XCL: Enter = A)
import os, struct, fcntl, time, sys, ctypes

FIFO = sys.argv[1] if len(sys.argv) > 1 else '/tmp/vpad'
UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_ABSBIT = 0x40045564, 0x40045565, 0x40045567
UI_DEV_CREATE, UI_DEV_DESTROY = 0x5501, 0x5502
EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
BTN = {'a': 0x130, 'b': 0x131, 'x': 0x133, 'y': 0x134, 'lb': 0x136, 'rb': 0x137,
       'back': 0x13a, 'start': 0x13b, 'guide': 0x13c, 'ls': 0x13d, 'rs': 0x13e}
ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ, HAT_X, HAT_Y = 0, 1, 2, 3, 4, 5, 0x10, 0x11
DPAD = {'up': (HAT_Y, -1), 'down': (HAT_Y, 1), 'left': (HAT_X, -1), 'right': (HAT_X, 1)}

fd = os.open('/dev/uinput', os.O_WRONLY | os.O_NONBLOCK)
fcntl.ioctl(fd, UI_SET_EVBIT, EV_KEY)
fcntl.ioctl(fd, UI_SET_EVBIT, EV_ABS)
for c in BTN.values():
    fcntl.ioctl(fd, UI_SET_KEYBIT, c)
absmax = [0] * 64; absmin = [0] * 64; absflat = [0] * 64; absfuzz = [0] * 64
for a in (ABS_X, ABS_Y, ABS_RX, ABS_RY):
    absmin[a], absmax[a], absflat[a], absfuzz[a] = -32768, 32767, 128, 16
for a in (ABS_Z, ABS_RZ):
    absmin[a], absmax[a] = 0, 255
for a in (HAT_X, HAT_Y):
    absmin[a], absmax[a] = -1, 1
for a in (ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ, HAT_X, HAT_Y):
    fcntl.ioctl(fd, UI_SET_ABSBIT, a)
# uinput_user_dev: name[80], id{bustype,vendor,product,version}, ff_effects_max, abs arrays
dev = struct.pack('80sHHHHi', b'Microsoft X-Box 360 pad', 3, 0x045e, 0x028e, 0x0114, 0)
dev += struct.pack('64i', *absmax) + struct.pack('64i', *absmin) + struct.pack('64i', *absfuzz) + struct.pack('64i', *absflat)
os.write(fd, dev)
fcntl.ioctl(fd, UI_DEV_CREATE)

KEYS = {'enter': 28, 'space': 57, 'esc': 1, 'backspace': 14}
kfd = os.open('/dev/uinput', os.O_WRONLY | os.O_NONBLOCK)
fcntl.ioctl(kfd, UI_SET_EVBIT, EV_KEY)
for c in KEYS.values():
    fcntl.ioctl(kfd, UI_SET_KEYBIT, c)
os.write(kfd, struct.pack('80sHHHHi', b'vpad keyboard', 3, 0x1234, 0x5678, 1, 0) + struct.pack('256i', *([0] * 256)))
fcntl.ioctl(kfd, UI_DEV_CREATE)

def kpress(code, sec):
    for v in (1, 0):
        os.write(kfd, struct.pack('llHHi', 0, 0, EV_KEY, code, v)); os.write(kfd, struct.pack('llHHi', 0, 0, EV_SYN, 0, 0))
        if v: time.sleep(sec)

def ev(t, c, v):
    os.write(fd, struct.pack('llHHi', 0, 0, t, c, v))

def syn():
    ev(EV_SYN, 0, 0)

def press(code, sec):
    ev(EV_KEY, code, 1); syn(); time.sleep(sec); ev(EV_KEY, code, 0); syn()

def run(cmd):
    p = cmd.split(':')
    if p[0] in BTN:
        press(BTN[p[0]], 0.15)
    elif p[0] in DPAD:
        a, v = DPAD[p[0]]
        ev(EV_ABS, a, v); syn(); time.sleep(0.15); ev(EV_ABS, a, 0); syn()
    elif p[0] == 'dhold':
        a, v = DPAD[p[1]]
        ev(EV_ABS, a, v); syn(); time.sleep(float(p[2])); ev(EV_ABS, a, 0); syn()
    elif p[0] == 'hold':
        press(BTN[p[1]], float(p[2]))
    elif p[0] == 'stick':
        ax, ay = (ABS_X, ABS_Y) if p[1] == 'l' else (ABS_RX, ABS_RY)
        ev(EV_ABS, ax, int(float(p[2]) * 32767)); ev(EV_ABS, ay, int(float(p[3]) * 32767)); syn()
        time.sleep(float(p[4])); ev(EV_ABS, ax, 0); ev(EV_ABS, ay, 0); syn()
    elif p[0] == 'trig':
        a = ABS_Z if p[1] == 'l' else ABS_RZ
        ev(EV_ABS, a, int(float(p[2]) * 255)); syn(); time.sleep(float(p[3])); ev(EV_ABS, a, 0); syn()
    elif p[0] == 'key':
        kpress(KEYS[p[1]], float(p[2]) if len(p) > 2 else 0.15)
    elif p[0] == 'sleep':
        time.sleep(float(p[1]))
    elif p[0] == 'quit':
        raise SystemExit

if not os.path.exists(FIFO):
    os.mkfifo(FIFO)
print('vpad ready', flush=True)
try:
    while True:
        with open(FIFO) as f:
            for line in f:
                for cmd in line.split():
                    try:
                        run(cmd.strip())
                    except (KeyError, IndexError, ValueError) as e:
                        print('bad command', cmd, e, flush=True)
finally:
    fcntl.ioctl(fd, UI_DEV_DESTROY)

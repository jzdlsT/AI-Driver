"""Synthetic input arrays only. Run with python -m unittest discover -s probes."""
import unittest
from io import BytesIO
import numpy as np
from PIL import Image
from cockpit import FrameGate


def packet(*, flat=False, glove=False, flip=False, size=(1280,720)):
    w,h=size
    frame=np.zeros((h,w,3),dtype=np.uint8)
    if not flat:
        frame[215:320,600:800]=80 if flip else 190
    if glove:
        frame[430:500,600:680,0]=240
    buf=BytesIO()
    Image.fromarray(frame).save(buf,format='JPEG',quality=95)
    return buf.getvalue()


class TestGate(unittest.TestCase):
    def setUp(self):
        self.g=FrameGate()
        self.frame=packet()

    def test_only_visible_input(self):
        v=self.g.push(self.frame,1,1.01)
        self.assertEqual(v.scene.shape,(90,160,3))
        self.assertEqual(v.dial.shape,(105,120,3))
        masked=self.g.push(packet(glove=True),1.05,1.06)
        self.assertIsNone(masked.dial)
        self.assertEqual(masked.status,'dial_masked')

    def test_frozen_windshield_despite_dial_changes(self):
        for step in range(8):
            self.g.push(packet(glove=step%2),step*.05,step*.05+.01)
        self.assertEqual(self.g.reason,'unchanged')
        self.assertIsNone(self.g.poll(.37))
        self.assertIsNotNone(self.g.push(packet(flip=True),.4,.41))

    def test_silence_and_clock(self):
        self.g.push(self.frame,1,1.01)
        self.assertIsNone(self.g.poll(1.16))
        self.assertIsNone(self.g.push(self.frame,2,2.3))
        self.assertIsNone(self.g.push(self.frame,3,2))
        self.assertIsNone(self.g.push(self.frame,float('nan'),3))
        self.assertIsNone(self.g.push(self.frame,3.8,3.81))
        self.assertEqual(self.g.reason,'unchanged')
        self.assertIsNotNone(self.g.push(packet(flip=True),4,4.01))
        self.assertIsNone(self.g.push(self.frame,3.99,4.02))
        self.assertIsNone(self.g.poll(4.03))

    def test_invalid_after_good_frame(self):
        for data in [b'bad',self.frame[:100],packet(size=(640,360)),packet(flat=True)]:
            g=FrameGate()
            self.assertIsNotNone(g.push(self.frame,1,1.01))
            self.assertIsNone(g.push(data,1.05,1.06))
            self.assertIsNone(g.poll(1.07))


if __name__=='__main__':
    unittest.main()

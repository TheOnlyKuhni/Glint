# Converts Real-ESRGAN realesr-general-x4v3 (BSD-3-Clause) to Core ML for Glint (Glint/Resources/Models/RealESRGANx4.mlpackage).
# Needs Python 3.12 with torch==2.7.0, coremltools and numpy, and realesr-general-x4v3.pth from
# https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesr-general-x4v3.pth in the current folder.

import torch, torch.nn as nn, torch.nn.functional as F, coremltools as ct, numpy as np

class SRVGGNetCompact(nn.Module):
    def __init__(self, num_feat=64, num_conv=32, upscale=4):
        super().__init__()
        self.upscale = upscale
        body = [nn.Conv2d(3, num_feat, 3, 1, 1), nn.PReLU(num_parameters=num_feat)]
        for _ in range(num_conv):
            body += [nn.Conv2d(num_feat, num_feat, 3, 1, 1), nn.PReLU(num_parameters=num_feat)]
        body += [nn.Conv2d(num_feat, 3 * upscale * upscale, 3, 1, 1)]
        self.body = nn.ModuleList(body)
        self.upsampler = nn.PixelShuffle(upscale)
    def forward(self, x):
        out = x
        for layer in self.body: out = layer(out)
        out = self.upsampler(out)
        return out + F.interpolate(x, scale_factor=self.upscale, mode='nearest')

class Wrapped(nn.Module):
    def __init__(self, net): super().__init__(); self.net = net
    def forward(self, x):  # x: 0…1 RGB
        return torch.clamp(self.net(x), 0, 1) * 255

state = torch.load('realesr-general-x4v3.pth', map_location='cpu', weights_only=True)
state = state.get('params_ema', state.get('params', state))
net = SRVGGNetCompact(); net.load_state_dict(state, strict=True); net.eval()
model = Wrapped(net).eval()
tile = 256
example = torch.rand(1, 3, tile, tile)
traced = torch.jit.trace(model, example)
ml = ct.convert(traced,
    inputs=[ct.ImageType(name='image', shape=example.shape, scale=1/255.0, color_layout=ct.colorlayout.RGB)],
    outputs=[ct.ImageType(name='upscaled', color_layout=ct.colorlayout.RGB)],
    convert_to='mlprogram', compute_precision=ct.precision.FLOAT16, minimum_deployment_target=ct.target.macOS13)
ml.short_description = 'Real-ESRGAN realesr-general-x4v3 (BSD-3-Clause, Xintao Wang): 4x upscaling of a 256x256 RGB tile.'
ml.author = 'Xintao Wang et al. (Real-ESRGAN); converted for Glint'
ml.license = 'BSD-3-Clause'
ml.save('RealESRGANx4.mlpackage')

# CoFish 黑白菜单栏图标 · 四部分编辑稿

来源：[Figma 编辑稿 78:3](https://www.figma.com/design/PA5zTd1k6ukiKlzNsmFHgj/TeethStory?node-id=78-3)。用户本次修改缩小呆毛、上移头发与发箍，并调整下颌。保留四个独立矢量图层和可调下颌描边。

原图形宽约1024.379px，略宽于1024px画板。以整体中心左移约6.407px，并等比缩小0.134585%，使发梢边界落在x=0.5..1023.5内。Figma中同步修改，调整前版本98:3已隐藏锁定备份。

`Figma-Source.svg` 是平移后的实际导出。`build.py` 读取三个填充路径及一个圆端描边；`RenderTemplate.swift` 延续原有矢量渲染方式，在任何裁切前检查全部实际曲线与描边边界都在画板内。不能用控制点包围盒代替曲线实际边界。最终18pt模板仍带1pt外部透明留白。

```sh
python3 Design/CoFish/MenuIcon-v7/build.py
cp Design/CoFish/MenuIcon-v7/MenuBar/CoFish-Menu.pdf Native/FishStatusGlass/Resources/CoFish-Menu.pdf
python3 Native/FishStatusGlass/build.py
```

`MenuBar/Source-Bounds.json`记录完整曲线边界；`Template-Validation.json`验证1×／2×／3×黑色RGB、非空alpha和透明外缘。原生插件继续使用18pt矢量PDF和系统模板着色，彩色应用图标仍为`../Icon-v6/CoFish.icon`。

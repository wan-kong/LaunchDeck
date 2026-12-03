//go:build ignore

// Run from the project root: go run resources/generate.go
package main

import (
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
)

func rounded(x, y, l, t, r, b, radius float64) bool {
	cx := math.Max(l+radius, math.Min(x, r-radius))
	cy := math.Max(t+radius, math.Min(y, b-radius))
	return x >= l && x <= r && y >= t && y <= b && (x-cx)*(x-cx)+(y-cy)*(y-cy) <= radius*radius
}
func pixel(x, y float64) color.NRGBA {
	if !rounded(x, y, 48, 48, 976, 976, 208) {
		return color.NRGBA{}
	}
	c := color.NRGBA{R: 27, G: 34, B: 49, A: 255}
	for i := 0; i < 3; i++ {
		yc := float64(330 + i*182)
		if rounded(x, y, 245, yc-18, 779, yc+18, 18) {
			c = color.NRGBA{R: 117, G: 135, B: 159, A: 255}
		}
		xc := float64(660)
		if i == 1 {
			xc = 365
		}
		if math.Hypot(x-xc, y-yc) < 52 {
			c = color.NRGBA{R: 237, G: 242, B: 250, A: 255}
			if i != 1 {
				c = color.NRGBA{R: 69, G: 146, B: 255, A: 255}
			}
		}
	}
	return c
}
func main() {
	img := image.NewNRGBA(image.Rect(0, 0, 1024, 1024))
	for y := 0; y < 1024; y++ {
		for x := 0; x < 1024; x++ {
			var r, g, b, a uint32
			for sy := 0; sy < 2; sy++ {
				for sx := 0; sx < 2; sx++ {
					c := pixel(float64(x)+float64(sx)/2+.25, float64(y)+float64(sy)/2+.25)
					r += uint32(c.R)
					g += uint32(c.G)
					b += uint32(c.B)
					a += uint32(c.A)
				}
			}
			img.SetNRGBA(x, y, color.NRGBA{uint8(r / 4), uint8(g / 4), uint8(b / 4), uint8(a / 4)})
		}
	}
	f, err := os.Create("resources/icon.png")
	if err != nil {
		panic(err)
	}
	defer f.Close()
	if err := png.Encode(f, img); err != nil {
		panic(err)
	}
}

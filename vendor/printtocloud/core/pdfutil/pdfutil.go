package pdfutil

import (
	"bytes"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

type PDFInfo struct {
	Pages       int
	PaperSize   string
	PaperID     int // Windows DMPAPER_*
	WidthMM     float64
	HeightMM    float64
	Orientation int // 1=Portrait, 2=Landscape
}

var (
	rePageType = regexp.MustCompile(`/Type\s*/Page\b[^s]`)
	reMediaBox = regexp.MustCompile(`/MediaBox\s*\[\s*([0-9.-]+)\s+([0-9.-]+)\s+([0-9.-]+)\s+([0-9.-]+)\s*\]`)
	reCount    = regexp.MustCompile(`/Count\s+(\d+)`)
)

// Inspect reads basic page count and dimensions from a PDF file.
func Inspect(path string) PDFInfo {
	info := PDFInfo{
		Pages:       1,
		PaperSize:   "A4",
		PaperID:     9,
		WidthMM:     210.0,
		HeightMM:    297.0,
		Orientation: 1,
	}

	// Prefer macOS mdls / CoreGraphics via swift or python if available? Pure Go regex is instant and works even in CUPS sandbox!
	data, err := os.ReadFile(path)
	if err != nil {
		return info
	}

	// Count pages: count `/Type /Page` (not `/Pages`), fallback to max `/Count N`
	matches := rePageType.FindAllIndex(data, -1)
	if len(matches) > 0 {
		info.Pages = len(matches)
	} else {
		maxCount := 0
		for _, m := range reCount.FindAllSubmatch(data, -1) {
			if n, err := strconv.Atoi(string(m[1])); err == nil && n > maxCount {
				maxCount = n
			}
		}
		if maxCount > 0 {
			info.Pages = maxCount
		}
	}

	// Try mdls as a cross-check if PDF uses compressed object streams (PDF 1.5+) where /Type /Page is inside FlateDecode ObjStm!
	if info.Pages <= 1 && bytes.Contains(data, []byte("/ObjStm")) {
		if out, err := exec.Command("/usr/bin/mdls", "-raw", "-name", "kMDItemNumberOfPages", path).Output(); err == nil {
			s := strings.TrimSpace(string(out))
			if n, err := strconv.Atoi(s); err == nil && n > 0 {
				info.Pages = n
			}
		}
	}

	// Detect MediaBox for paper size
	if m := reMediaBox.FindSubmatch(data); len(m) == 5 {
		x0, _ := strconv.ParseFloat(string(m[1]), 64)
		y0, _ := strconv.ParseFloat(string(m[2]), 64)
		x1, _ := strconv.ParseFloat(string(m[3]), 64)
		y1, _ := strconv.ParseFloat(string(m[4]), 64)
		wMM := math.Abs(x1-x0) * 25.4 / 72.0
		hMM := math.Abs(y1-y0) * 25.4 / 72.0
		if wMM > 20 && hMM > 20 {
			if wMM > hMM {
				info.Orientation = 2
				info.WidthMM, info.HeightMM = hMM, wMM
			} else {
				info.Orientation = 1
				info.WidthMM, info.HeightMM = wMM, hMM
			}
			info.PaperSize, info.PaperID = MatchPaperSize(info.WidthMM, info.HeightMM)
		}
	}
	return info
}

func MatchPaperSize(wMM, hMM float64) (string, int) {
	type paper struct {
		name string
		id   int
		w, h float64
	}
	papers := []paper{
		{"A4", 9, 210, 297},
		{"A3", 8, 297, 420},
		{"A5", 11, 148, 210},
		{"B5", 13, 182, 257},
		{"B4", 12, 257, 364},
		{"Letter", 1, 215.9, 279.4},
		{"Legal", 5, 215.9, 355.6},
	}
	bestName, bestID := "A4", 9
	bestDist := 999999.0
	for _, p := range papers {
		d := math.Abs(wMM-p.w) + math.Abs(hMM-p.h)
		if d < bestDist {
			bestDist = d
			bestName = p.name
			bestID = p.id
		}
	}
	if bestDist > 25 {
		return "A4", 9
	}
	return bestName, bestID
}

func PaperByName(name string) (string, int, float64, float64) {
	switch strings.ToLower(strings.TrimSpace(name)) {
	case "a3", "iso_a3_297x420mm":
		return "A3", 8, 297, 420
	case "a5", "iso_a5_148x210mm":
		return "A5", 11, 148, 210
	case "b5", "jis_b5_182x257mm":
		return "B5", 13, 182, 257
	case "b4", "jis_b4_257x364mm":
		return "B4", 12, 257, 364
	case "letter", "na_letter_8.5x11in":
		return "Letter", 1, 215.9, 279.4
	case "legal", "na_legal_8.5x14in":
		return "Legal", 5, 215.9, 355.6
	default:
		return "A4", 9, 210, 297
	}
}

// ConvertToPDF converts common document and image formats to a temporary PDF file using native macOS tools.
// If the input is already a PDF, it returns inputPath directly with a no-op cleanup.
func ConvertToPDF(inputPath string) (string, func(), error) {
	noop := func() {}
	ext := strings.ToLower(filepath.Ext(inputPath))
	if ext == ".pdf" {
		return inputPath, noop, nil
	}

	tmpPDF, err := os.CreateTemp("", "ptc_conv_*.pdf")
	if err != nil {
		return "", noop, err
	}
	outPath := tmpPDF.Name()
	tmpPDF.Close()
	cleanup := func() { _ = os.Remove(outPath) }

	switch ext {
	case ".png", ".jpg", ".jpeg", ".heic", ".heif", ".tif", ".tiff", ".bmp", ".gif", ".webp":
		cmd := exec.Command("/usr/bin/sips", "-s", "format", "pdf", inputPath, "--out", outPath)
		if out, err := cmd.CombinedOutput(); err != nil {
			cleanup()
			return "", noop, fmt.Errorf("sips convert image to PDF failed: %v (%s)", err, strings.TrimSpace(string(out)))
		}
		return outPath, cleanup, nil

	case ".doc", ".docx", ".rtf", ".odt", ".webarchive":
		// Convert rich office/RTF docs to HTML via macOS textutil, then to PDF via cupsfilter
		tmpHTML, err := os.CreateTemp("", "ptc_conv_*.html")
		if err != nil {
			cleanup()
			return "", noop, err
		}
		htmlPath := tmpHTML.Name()
		tmpHTML.Close()
		defer os.Remove(htmlPath)

		if out, err := exec.Command("/usr/bin/textutil", "-convert", "html", "-output", htmlPath, inputPath).CombinedOutput(); err != nil {
			cleanup()
			return "", noop, fmt.Errorf("textutil convert failed: %v (%s)", err, strings.TrimSpace(string(out)))
		}
		if err := runCupsFilterToPDF(htmlPath, outPath); err != nil {
			cleanup()
			return "", noop, err
		}
		return outPath, cleanup, nil

	case ".txt", ".md", ".log", ".csv", ".json", ".xml", ".html", ".htm", ".ps", ".eps":
		if err := runCupsFilterToPDF(inputPath, outPath); err != nil {
			cleanup()
			return "", noop, err
		}
		return outPath, cleanup, nil

	default:
		// Try cupsfilter as a generic fallback; for Excel/PPT/Pages/etc. suggest Cmd+P virtual printer
		if err := runCupsFilterToPDF(inputPath, outPath); err == nil {
			return outPath, cleanup, nil
		}
		cleanup()
		return "", noop, fmt.Errorf("格式 %s 请在对应应用中按 ⌘P 选择「PrintToCloud 云打印」虚拟打印机打印", ext)
	}
}

func runCupsFilterToPDF(inPath, outPath string) error {
	cmd := exec.Command("/usr/sbin/cupsfilter", "-m", "application/pdf", inPath)
	outFile, err := os.Create(outPath)
	if err != nil {
		return err
	}
	defer outFile.Close()
	cmd.Stdout = outFile
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("cupsfilter failed: %v (%s)", err, strings.TrimSpace(stderr.String()))
	}
	st, err := outFile.Stat()
	if err != nil || st.Size() < 32 {
		return fmt.Errorf("cupsfilter produced empty output")
	}
	return nil
}

package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"printtocloud/config"
	"printtocloud/pdfutil"
	"printtocloud/protocol"
	"strconv"
	"strings"
)

// CUPS backend exit codes
const (
	cupsBackendOK     = 0
	cupsBackendFailed = 1
)

func main() {
	// CUPS device discovery mode (0 arguments)
	if len(os.Args) == 1 {
		fmt.Println(`direct printtocloud://default "PrintToCloud" "PrintToCloud Cloud Printer" "MFG:Ronsung;MDL:PrintToCloud;CMD:PDF;"`)
		os.Exit(cupsBackendOK)
	}

	// CUPS backend invocation:
	// argv[1]=job-id argv[2]=user argv[3]=title argv[4]=copies argv[5]=options [argv[6]=filename]
	if len(os.Args) < 6 {
		fmt.Fprintf(os.Stderr, "Usage: %s job-id user title copies options [file]\n", os.Args[0])
		os.Exit(cupsBackendFailed)
	}

	cupsJobID := os.Args[1]
	cupsUser := os.Args[2]
	cupsTitle := os.Args[3]
	copies, _ := strconv.Atoi(os.Args[4])
	if copies <= 0 {
		copies = 1
	}
	optionsStr := os.Args[5]

	var pdfPath string
	var tempFile string
	if len(os.Args) >= 7 && os.Args[6] != "" {
		pdfPath = os.Args[6]
	} else {
		f, err := os.CreateTemp("", "printtocloud_cups_*.pdf")
		if err != nil {
			fmt.Fprintf(os.Stderr, "ERROR: create temp file: %v\n", err)
			os.Exit(cupsBackendFailed)
		}
		tempFile = f.Name()
		if _, err := io.Copy(f, os.Stdin); err != nil {
			f.Close()
			_ = os.Remove(tempFile)
			fmt.Fprintf(os.Stderr, "ERROR: read print data from stdin: %v\n", err)
			os.Exit(cupsBackendFailed)
		}
		f.Close()
		pdfPath = tempFile
		defer os.Remove(tempFile)
	}

	cfg, err := config.Load()
	if err != nil {
		fmt.Fprintf(os.Stderr, "ERROR: load PrintToCloud config: %v\n", err)
		os.Exit(cupsBackendFailed)
	}
	if cfg.ServerIP == "" {
		fmt.Fprintf(os.Stderr, "ERROR: PrintToCloud server IP not configured. Open PrintToCloud app first.\n")
		os.Exit(cupsBackendFailed)
	}
	if cfg.Username == "" {
		fmt.Fprintf(os.Stderr, "ERROR: PrintToCloud user not logged in. Open PrintToCloud app and login first.\n")
		os.Exit(cupsBackendFailed)
	}

	opts := parseCUPSOptions(optionsStr)
	info := pdfutil.Inspect(pdfPath)

	// Override paper size if specified in CUPS options
	if media := firstNonEmpty(opts["PageSize"], opts["media"]); media != "" {
		info.PaperSize, info.PaperID, info.WidthMM, info.HeightMM = pdfutil.PaperByName(media)
	}

	// Color mode: ColorModel=RGB/Color vs Gray/Mono
	colorVal := protocol.ColorMono
	cm := strings.ToLower(firstNonEmpty(opts["ColorModel"], opts["print-color-mode"]))
	if cm == "rgb" || cm == "color" || cm == "cmyk" {
		colorVal = protocol.ColorFull
	}

	// Duplex mode: sides=two-sided-long-edge / two-sided-short-edge / Duplex=DuplexNoTumble
	duplexVal := protocol.DuplexSimplex
	sides := strings.ToLower(firstNonEmpty(opts["sides"], opts["Duplex"]))
	switch sides {
	case "two-sided-long-edge", "duplexnotumble":
		duplexVal = protocol.DuplexLong
	case "two-sided-short-edge", "duplextumble":
		duplexVal = protocol.DuplexShort
	}

	docName := cupsTitle
	if docName == "" {
		docName = fmt.Sprintf("macOS_Print_%s.pdf", cupsJobID)
	}
	osUser := cfg.OSUser
	if cupsUser != "" {
		osUser = cupsUser
	}

	fmt.Fprintf(os.Stderr, "INFO: Uploading '%s' (%d pages x %d copies) to PrintToCloud %s:%d as %s...\n",
		docName, info.Pages, copies, cfg.ServerIP, cfg.ServerPort, cfg.Username)

	client := protocol.NewClient(cfg.ServerIP, cfg.ServerPort)
	cloudJobID, err := client.SubmitPrintJob(protocol.SubmitOptions{
		Username:     cfg.Username,
		OSUser:       osUser,
		DocumentName: docName,
		PDFPath:      pdfPath,
		Pages:        info.Pages,
		Copies:       copies,
		Color:        colorVal,
		Duplex:       duplexVal,
		PaperSize:    info.PaperSize,
		PaperID:      info.PaperID,
		WidthMM:      info.WidthMM,
		HeightMM:     info.HeightMM,
		Orientation:  info.Orientation,
		Resolution:   600,
	})
	if err != nil {
		fmt.Fprintf(os.Stderr, "ERROR: PrintToCloud submit failed: %v\n", err)
		os.Exit(cupsBackendFailed)
	}

	fmt.Fprintf(os.Stderr, "INFO: PrintToCloud job submitted successfully (cloud_job_id=%s)\n", cloudJobID)
	// Best-effort macOS notification
	_ = exec.Command("/usr/bin/osascript", "-e",
		fmt.Sprintf(`display notification "已上传至云打印 (%d页×%d份)" with title "PrintToCloud" subtitle %q`,
			info.Pages, copies, docName)).Start()
	os.Exit(cupsBackendOK)
}

func parseCUPSOptions(s string) map[string]string {
	m := map[string]string{}
	for _, tok := range strings.Fields(s) {
		if k, v, ok := strings.Cut(tok, "="); ok {
			m[k] = v
		}
	}
	return m
}

func firstNonEmpty(vals ...string) string {
	for _, v := range vals {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

package protocol

import (
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"math"
	"math/big"
	"net"
	"os"
	"strings"
	"time"
	"unicode/utf16"
)

const (
	RequestPackSize  = 0x3a4 // 932 bytes
	ResponsePackSize = 0x130 // 304 bytes
	AuthPackSize     = 0x584 // 1412 bytes
	PrintJobSize     = 0xdf4 // 3572 bytes
	UserInfoSize     = 0xb7c // 2940 bytes

	CmdEnd           = 0x46
	CmdData          = 0x48
	CmdGetUserInfo   = 0x79
	CmdAuth          = 0x95
	CmdUpdateUser    = 0xa5
	CmdJobControl    = 0xad
	CmdGetJobID      = 0x127
	CmdSubmitJob     = 0x193
	CmdGetPrinters   = 0x194
	CmdFollowMeStat  = 0x1a6
	CmdGetQueue      = 0x1a8
	CmdCancelJobID   = 0x1aa
	CmdUploadFile    = 0x2bf

	AuthSubLogin     = 0x00
	AuthSubCheckType = 0x12
	AuthSubChangePwd = 0x13

	ColorMono  = 1
	ColorFull  = 2

	DuplexSimplex = 0
	DuplexLong    = 1
	DuplexShort   = 2
)

type Client struct {
	Host    string
	Port    int
	Timeout time.Duration
}

func NewClient(host string, port int) *Client {
	if port == 0 {
		port = 12600
	}
	return &Client{
		Host:    host,
		Port:    port,
		Timeout: 10 * time.Second,
	}
}

// HexEncodeUTF16LE encodes a UTF-8 string into uppercase HEX(UTF-16LE), matching PrintToCloud.exe FUN_0040ad50.
func HexEncodeUTF16LE(s string) string {
	if s == "" {
		return ""
	}
	u16 := utf16.Encode([]rune(s))
	buf := make([]byte, len(u16)*2)
	for i, v := range u16 {
		binary.LittleEndian.PutUint16(buf[i*2:], v)
	}
	return strings.ToUpper(hex.EncodeToString(buf))
}

// HexDecodeUTF16LE decodes HEX(UTF-16LE) back to a UTF-8 string, matching FUN_0040b5b0.
func HexDecodeUTF16LE(s string) string {
	s = strings.TrimSpace(s)
	if s == "" || len(s)%4 != 0 {
		return s
	}
	b, err := hex.DecodeString(s)
	if err != nil {
		return s
	}
	u16 := make([]uint16, len(b)/2)
	for i := range u16 {
		u16[i] = binary.LittleEndian.Uint16(b[i*2:])
	}
	return strings.TrimRight(string(utf16.Decode(u16)), "\x00")
}

func putCString(dst []byte, offset, maxLen int, val string) {
	if offset+maxLen > len(dst) {
		maxLen = len(dst) - offset
	}
	if maxLen <= 0 {
		return
	}
	b := []byte(val)
	if len(b) >= maxLen {
		b = b[:maxLen-1]
	}
	copy(dst[offset:], b)
	dst[offset+len(b)] = 0
}

func getCString(src []byte, offset, maxLen int) string {
	if offset >= len(src) {
		return ""
	}
	end := offset + maxLen
	if end > len(src) {
		end = len(src)
	}
	chunk := src[offset:end]
	if idx := strings.IndexByte(string(chunk), 0); idx >= 0 {
		return string(chunk[:idx])
	}
	return string(chunk)
}

func (c *Client) dial() (net.Conn, error) {
	addr := fmt.Sprintf("%s:%d", c.Host, c.Port)
	conn, err := net.DialTimeout("tcp", addr, c.Timeout)
	if err != nil {
		return nil, fmt.Errorf("connect %s failed: %w", addr, err)
	}
	_ = conn.SetDeadline(time.Now().Add(c.Timeout))
	return conn, nil
}

func sendPacket(w io.Writer, cmd uint32, payload []byte) error {
	var hdr [8]byte
	binary.LittleEndian.PutUint32(hdr[0:4], cmd)
	binary.LittleEndian.PutUint32(hdr[4:8], uint32(len(payload)))
	if _, err := w.Write(hdr[:]); err != nil {
		return err
	}
	if len(payload) > 0 {
		if _, err := w.Write(payload); err != nil {
			return err
		}
	}
	return nil
}

func recvPacket(r io.Reader) (uint32, []byte, error) {
	var hdr [8]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return 0, nil, err
	}
	cmd := binary.LittleEndian.Uint32(hdr[0:4])
	ln := binary.LittleEndian.Uint32(hdr[4:8])
	if ln > 64*1024*1024 {
		return 0, nil, fmt.Errorf("packet too large: %d", ln)
	}
	var payload []byte
	if ln > 0 {
		payload = make([]byte, ln)
		if _, err := io.ReadFull(r, payload); err != nil {
			return 0, nil, err
		}
	}
	return cmd, payload, nil
}

func hostnameShort() string {
	h, err := os.Hostname()
	if err != nil || h == "" {
		return "MacBook"
	}
	h = strings.TrimSuffix(h, ".local")
	if len(h) > 30 {
		h = h[:30]
	}
	return h
}

func localMAC(ip string) string {
	ifaces, err := net.Interfaces()
	if err != nil {
		return "00-00-00-00-00-00"
	}
	for _, iface := range ifaces {
		if len(iface.HardwareAddr) == 6 && (iface.Flags&net.FlagLoopback) == 0 && (iface.Flags&net.FlagUp) != 0 {
			addrs, _ := iface.Addrs()
			for _, a := range addrs {
				if strings.HasPrefix(a.String(), ip+"/") {
					return strings.ToUpper(strings.ReplaceAll(iface.HardwareAddr.String(), ":", "-"))
				}
			}
		}
	}
	for _, iface := range ifaces {
		if len(iface.HardwareAddr) == 6 && (iface.Flags&net.FlagLoopback) == 0 {
			return strings.ToUpper(strings.ReplaceAll(iface.HardwareAddr.String(), ":", "-"))
		}
	}
	return "00-00-00-00-00-00"
}

type ServerStatus struct {
	Online     bool   `json:"online"`
	Flags      uint32 `json:"flags"`
	Rights     uint32 `json:"rights"`
	ServerName string `json:"server_name,omitempty"`
}

// GetFollowMeStatus queries server status (cmd 0x1a6).
func (c *Client) GetFollowMeStatus() (*ServerStatus, error) {
	conn, err := c.dial()
	if err != nil {
		return nil, err
	}
	defer conn.Close()

	req := make([]byte, RequestPackSize)
	if tcpAddr, ok := conn.LocalAddr().(*net.TCPAddr); ok {
		ip := tcpAddr.IP.String()
		putCString(req, 0x100, 256, ip)
		putCString(req, 0x2a4, 128, localMAC(ip))
	}
	putCString(req, 0x324, 128, HexEncodeUTF16LE(hostnameShort()))

	if err := sendPacket(conn, CmdFollowMeStat, req); err != nil {
		return nil, err
	}
	_, resp, err := recvPacket(conn)
	if err != nil {
		return nil, err
	}
	if len(resp) < 24 {
		return nil, errors.New("short status response")
	}
	return &ServerStatus{
		Online:     true,
		Flags:      binary.LittleEndian.Uint32(resp[0:4]),
		Rights:     binary.LittleEndian.Uint32(resp[16:20]),
		ServerName: getCString(resp, 24, 256),
	}, nil
}

// Authenticate verifies username (and optional password) against server (cmd 0x95).
func (c *Client) Authenticate(username, password string) error {
	if strings.TrimSpace(username) == "" {
		return errors.New("username cannot be empty")
	}
	hexUser := HexEncodeUTF16LE(username)
	hexHost := HexEncodeUTF16LE(hostnameShort())

	// Step 1: Check user type (0x12)
	{
		conn, err := c.dial()
		if err != nil {
			return err
		}
		req := make([]byte, RequestPackSize)
		auth := make([]byte, AuthPackSize)
		putCString(auth, 0x000, 256, hexUser)
		putCString(auth, 0x100, 256, password)
		binary.LittleEndian.PutUint32(auth[0x580:0x584], AuthSubCheckType)

		err = sendPacket(conn, CmdAuth, req)
		if err == nil {
			err = sendPacket(conn, CmdData, auth)
		}
		var resp []byte
		if err == nil {
			_, resp, err = recvPacket(conn)
		}
		conn.Close()
		if err != nil {
			return err
		}
		if len(resp) >= 4 {
			ret := int32(binary.LittleEndian.Uint32(resp[0:4]))
			if ret == -1 {
				return errors.New("user not found or rejected by server")
			}
		}
	}

	// Step 2: Authenticate (0x00)
	conn, err := c.dial()
	if err != nil {
		return err
	}
	defer conn.Close()

	req := make([]byte, RequestPackSize)
	binary.LittleEndian.PutUint32(req[0x200:0x204], 1)
	putCString(req, 0x324, 128, hexHost)

	auth := make([]byte, AuthPackSize)
	putCString(auth, 0x000, 256, hexUser)
	putCString(auth, 0x100, 256, password)
	putCString(auth, 0x300, 256, hexHost)
	binary.LittleEndian.PutUint32(auth[0x580:0x584], AuthSubLogin)

	if err := sendPacket(conn, CmdAuth, req); err != nil {
		return err
	}
	if err := sendPacket(conn, CmdData, auth); err != nil {
		return err
	}
	_, resp, err := recvPacket(conn)
	if err != nil {
		return err
	}
	if len(resp) < 4 {
		return errors.New("invalid auth response")
	}
	ret := int32(binary.LittleEndian.Uint32(resp[0:4]))
	if ret != 0 {
		return fmt.Errorf("authentication failed (code %d)", ret)
	}
	return nil
}

type PrintJob struct {
	JobID        string  `json:"job_id"`
	PrinterName  string  `json:"printer_name"`
	OSUser       string  `json:"os_user"`
	Username     string  `json:"username"`
	ComputerName string  `json:"computer_name"`
	DocumentName string  `json:"document_name"`
	SubmitTime   int64   `json:"submit_time"`
	PaperSize    string  `json:"paper_size"`
	Pages        int     `json:"pages"`
	Copies       int     `json:"copies"`
	TotalPages   int     `json:"total_pages"`
	Cost         float64 `json:"cost"`
	Color        int     `json:"color"`  // 1=Mono, 2=Color
	Duplex       int     `json:"duplex"` // 0=Simplex, 1/2=Duplex
	PaperDim     string  `json:"paper_dim"`
	StatusFlags  uint32  `json:"status_flags"`
	StatusText   string  `json:"status_text"`
	PaperID      int     `json:"paper_id"`
	Raw          []byte  `json:"-"`
}

type QueueResult struct {
	Username string     `json:"username"`
	Balance  float64    `json:"balance"`
	Jobs     []PrintJob `json:"jobs"`
}

func decodeJobStatus(flags uint32) string {
	if (flags & 0x4000) != 0 {
		return "已打印"
	}
	var parts []string
	if (flags & 0x2000) != 0 {
		parts = append(parts, "已暂停")
	}
	if (flags & 0x11) != 0 {
		parts = append(parts, "待审核")
	}
	if (flags & 0x0a) != 0 {
		parts = append(parts, "等待刷卡")
	}
	if len(parts) == 0 {
		return "待打印"
	}
	return strings.Join(parts, "/")
}

func parsePrintJob(raw []byte) PrintJob {
	j := PrintJob{
		JobID:        getCString(raw, 0x000, 20),
		PrinterName:  HexDecodeUTF16LE(getCString(raw, 0x014, 256)),
		OSUser:       HexDecodeUTF16LE(getCString(raw, 0x114, 256)),
		Username:     HexDecodeUTF16LE(getCString(raw, 0x214, 256)),
		ComputerName: HexDecodeUTF16LE(getCString(raw, 0x314, 256)),
		DocumentName: HexDecodeUTF16LE(getCString(raw, 0x514, 384)),
		SubmitTime:   int64(binary.LittleEndian.Uint32(raw[0x694:0x698])),
		PaperSize:    getCString(raw, 0x698, 48),
		Pages:        int(binary.LittleEndian.Uint32(raw[0x6c8:0x6cc])),
		Copies:       int(binary.LittleEndian.Uint32(raw[0x6cc:0x6d0])),
		TotalPages:   int(binary.LittleEndian.Uint32(raw[0x6d4:0x6d8])),
		Cost:         math.Float64frombits(binary.LittleEndian.Uint64(raw[0x75c:0x764])),
		Color:        int(binary.LittleEndian.Uint32(raw[0x764:0x768])),
		Duplex:       int(binary.LittleEndian.Uint32(raw[0x768:0x76c])),
		PaperDim:     getCString(raw, 0x894, 64),
		StatusFlags:  binary.LittleEndian.Uint32(raw[0x9d4:0x9d8]),
		PaperID:      int(binary.LittleEndian.Uint32(raw[0x9ec:0x9f0])),
		Raw:          append([]byte(nil), raw...),
	}
	j.StatusText = decodeJobStatus(j.StatusFlags)
	return j
}

// GetPrintQueue retrieves all queued cloud print jobs for the user (cmd 0x1a8).
func (c *Client) GetPrintQueue(username string) (*QueueResult, error) {
	conn, err := c.dial()
	if err != nil {
		return nil, err
	}
	defer conn.Close()

	req := make([]byte, RequestPackSize)
	putCString(req, 0x000, 256, HexEncodeUTF16LE(username))

	if err := sendPacket(conn, CmdGetQueue, req); err != nil {
		return nil, err
	}

	res := &QueueResult{
		Username: username,
		Jobs:     []PrintJob{},
	}
	for {
		cmd, data, err := recvPacket(conn)
		if err != nil {
			return nil, err
		}
		if cmd == CmdEnd {
			if len(data) >= 0x120 {
				res.Balance = math.Float64frombits(binary.LittleEndian.Uint64(data[0x118:0x120]))
			}
			break
		}
		if len(data) >= PrintJobSize {
			res.Jobs = append(res.Jobs, parsePrintJob(data[:PrintJobSize]))
		}
	}
	return res, nil
}

type JobActionType string

const (
	ActionDelete JobActionType = "delete"
	ActionPause  JobActionType = "pause"
	ActionResume JobActionType = "resume"
	ActionBW     JobActionType = "bw"
)

// ControlJob performs delete, pause, resume, or convert-to-B&W on a queued job (cmd 0xad).
func (c *Client) ControlJob(username, jobID string, action JobActionType) error {
	q, err := c.GetPrintQueue(username)
	if err != nil {
		return err
	}
	var target *PrintJob
	for i := range q.Jobs {
		if q.Jobs[i].JobID == jobID {
			target = &q.Jobs[i]
			break
		}
	}
	if target == nil {
		return fmt.Errorf("job %s not found in queue", jobID)
	}

	conn, err := c.dial()
	if err != nil {
		return err
	}
	defer conn.Close()

	req := make([]byte, RequestPackSize)
	jobBuf := make([]byte, PrintJobSize)
	copy(jobBuf, target.Raw)

	switch action {
	case ActionDelete:
		binary.LittleEndian.PutUint32(req[0x200:0x204], 1)
		binary.LittleEndian.PutUint32(req[0x204:0x208], 0)
	case ActionPause:
		binary.LittleEndian.PutUint32(req[0x22c:0x230], 1)
		binary.LittleEndian.PutUint32(jobBuf[0x874:0x878], 0)
	case ActionResume:
		binary.LittleEndian.PutUint32(req[0x21c:0x220], 2)
		binary.LittleEndian.PutUint32(req[0x220:0x224], 100001)
	case ActionBW:
		binary.LittleEndian.PutUint32(req[0x200:0x204], 1)
		binary.LittleEndian.PutUint32(req[0x204:0x208], 0)
		binary.LittleEndian.PutUint32(req[0x220:0x224], 100002)
	default:
		return fmt.Errorf("unknown action: %s", action)
	}

	if err := sendPacket(conn, CmdJobControl, req); err != nil {
		return err
	}
	if err := sendPacket(conn, CmdData, jobBuf); err != nil {
		return err
	}
	if _, _, err := recvPacket(conn); err != nil {
		return err
	}
	_ = sendPacket(conn, CmdEnd, req)
	return nil
}

// GenerateJobID tries server allocation (0x127) and falls back to a 16-digit random numeric ID.
func (c *Client) GenerateJobID() string {
	conn, err := c.dial()
	if err == nil {
		req := make([]byte, RequestPackSize)
		binary.LittleEndian.PutUint32(req[0x208:0x20c], 1)
		if sendPacket(conn, CmdGetJobID, req) == nil {
			if _, resp, err := recvPacket(conn); err == nil && len(resp) >= 0x110 {
				id := getCString(resp, 0xfe, 32)
				if len(id) >= 8 {
					conn.Close()
					return id
				}
			}
		}
		conn.Close()
	}
	// 16-digit numeric ID matching Windows server format (e.g. 1099246802907159)
	max := new(big.Int).Exp(big.NewInt(10), big.NewInt(15), nil)
	n, _ := rand.Int(rand.Reader, max)
	return fmt.Sprintf("1%015d", n.Int64())
}

// CancelJobID notifies the server to discard an incomplete job ID (0x1aa).
func (c *Client) CancelJobID(jobID string) {
	conn, err := c.dial()
	if err != nil {
		return
	}
	defer conn.Close()
	req := make([]byte, RequestPackSize)
	putCString(req, 0x000, 256, jobID)
	_ = sendPacket(conn, CmdCancelJobID, req)
}

// UploadFile uploads a file to the cloud print server via cmd 0x2bf (SendFileToServer2).
func (c *Client) UploadFile(filePath, acID, pageID string, isTxt bool, param8 uint32) error {
	f, err := os.Open(filePath)
	if err != nil {
		return err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return err
	}
	size := st.Size()
	if size <= 0 {
		return errors.New("empty file")
	}

	conn, err := c.dial()
	if err != nil {
		return err
	}
	defer conn.Close()
	// Give large uploads enough time
	_ = conn.SetDeadline(time.Now().Add(5 * time.Minute))

	req := make([]byte, RequestPackSize)
	putCString(req, 0x000, 256, acID)
	putCString(req, 0x100, 256, pageID)
	binary.LittleEndian.PutUint32(req[0x200:0x204], 1)
	binary.LittleEndian.PutUint32(req[0x204:0x208], 0)
	binary.LittleEndian.PutUint32(req[0x208:0x20c], 0) // param_5 = 0
	binary.LittleEndian.PutUint32(req[0x20c:0x210], 1)
	binary.LittleEndian.PutUint32(req[0x210:0x214], 0)
	binary.LittleEndian.PutUint32(req[0x21c:0x220], param8)
	if isTxt {
		binary.LittleEndian.PutUint32(req[0x220:0x224], 1)
	}

	if err := sendPacket(conn, CmdUploadFile, req); err != nil {
		return fmt.Errorf("send 0x2bf header: %w", err)
	}

	sizePack := make([]byte, ResponsePackSize)
	binary.LittleEndian.PutUint32(sizePack[0:4], uint32(size))
	if err := sendPacket(conn, CmdData, sizePack); err != nil {
		return fmt.Errorf("send file size pack: %w", err)
	}

	// Stream raw file bytes under cmd 0x48 using explicit Read/Write loop
	// (avoid io.CopyBuffer -> TCPConn.ReadFrom -> sendfile(2), which macOS CUPS sandbox blocks with EPERM)
	var hdr [8]byte
	binary.LittleEndian.PutUint32(hdr[0:4], CmdData)
	binary.LittleEndian.PutUint32(hdr[4:8], uint32(size))
	if _, err := conn.Write(hdr[:]); err != nil {
		return fmt.Errorf("send data header: %w", err)
	}
	buf := make([]byte, 64*1024)
	for {
		n, rerr := f.Read(buf)
		if n > 0 {
			written := 0
			for written < n {
				wn, werr := conn.Write(buf[written:n])
				if werr != nil {
					return fmt.Errorf("stream file data: %w", werr)
				}
				written += wn
			}
		}
		if rerr == io.EOF {
			break
		}
		if rerr != nil {
			return fmt.Errorf("read file data: %w", rerr)
		}
	}

	// Receive ack
	if _, _, err := recvPacket(conn); err != nil {
		return fmt.Errorf("recv upload ack: %w", err)
	}
	return nil
}

type SubmitOptions struct {
	Username     string
	OSUser       string
	DocumentName string
	PDFPath      string
	Pages        int
	Copies       int
	Color        int     // 1=Mono, 2=Color
	Duplex       int     // 0=Simplex, 1=DuplexLong, 2=DuplexShort
	PaperSize    string  // e.g. "A4"
	PaperID      int     // e.g. 9 for A4
	WidthMM      float64 // e.g. 210.0
	HeightMM     float64 // e.g. 297.0
	Orientation  int     // 1=Portrait, 2=Landscape
	Resolution   int     // e.g. 600
}

// SubmitPrintJob uploads the PDF + page size INI and registers the print job with the cloud server.
func (c *Client) SubmitPrintJob(opts SubmitOptions) (string, error) {
	if opts.Username == "" {
		return "", errors.New("not logged in: username is empty")
	}
	if opts.Pages <= 0 {
		opts.Pages = 1
	}
	if opts.Copies <= 0 {
		opts.Copies = 1
	}
	if opts.Color != ColorFull {
		opts.Color = ColorMono
	}
	if opts.PaperSize == "" {
		opts.PaperSize = "A4"
	}
	if opts.PaperID == 0 {
		opts.PaperID = 9
	}
	if opts.WidthMM <= 0 || opts.HeightMM <= 0 {
		opts.WidthMM, opts.HeightMM = 210.0, 297.0
	}
	if opts.Orientation == 0 {
		opts.Orientation = 1
	}
	if opts.Resolution == 0 {
		opts.Resolution = 600
	}
	if opts.OSUser == "" {
		opts.OSUser = opts.Username
	}
	if opts.DocumentName == "" {
		opts.DocumentName = "Document.pdf"
	}

	jobID := c.GenerateJobID()

	// 1. Upload PDF as <jobID>_0
	if err := c.UploadFile(opts.PDFPath, jobID+"_0", jobID, false, 1); err != nil {
		c.CancelJobID(jobID)
		return "", fmt.Errorf("upload PDF failed: %w", err)
	}

	// 2. Upload _z.spl paper size INI as <jobID>_z
	tmpZ, err := os.CreateTemp("", "ptc_z_*.spl")
	if err == nil {
		_, _ = fmt.Fprintf(tmpZ, "[Page]\r\ndefault=%d\r\n", opts.PaperID)
		tmpZPath := tmpZ.Name()
		tmpZ.Close()
		_ = c.UploadFile(tmpZPath, jobID+"_z", "", false, 0)
		_ = os.Remove(tmpZPath)
	}

	// 3. Submit PrintJobInfo (cmd 0x193 -> 0x48 -> recv -> 0x48 PrintJobInfo)
	conn, err := c.dial()
	if err != nil {
		c.CancelJobID(jobID)
		return "", err
	}
	defer conn.Close()

	hexUser := HexEncodeUTF16LE(opts.Username)
	hexOSUser := HexEncodeUTF16LE(opts.OSUser)
	hexPrinter := HexEncodeUTF16LE("printtocloud")
	hexHost := HexEncodeUTF16LE(hostnameShort())
	hexDoc := HexEncodeUTF16LE(opts.DocumentName)

	req1 := make([]byte, RequestPackSize)
	putCString(req1, 0x000, 256, hexUser)
	putCString(req1, 0x100, 256, hexOSUser)

	req2 := make([]byte, RequestPackSize) // empty printer selection -> FollowMe default

	if err := sendPacket(conn, CmdSubmitJob, req1); err != nil {
		c.CancelJobID(jobID)
		return "", fmt.Errorf("send 0x193: %w", err)
	}
	if err := sendPacket(conn, CmdData, req2); err != nil {
		c.CancelJobID(jobID)
		return "", fmt.Errorf("send printer req: %w", err)
	}

	_, resp, err := recvPacket(conn)
	if err != nil {
		c.CancelJobID(jobID)
		return "", fmt.Errorf("recv submit permission: %w", err)
	}
	if len(resp) >= 4 && binary.LittleEndian.Uint32(resp[0:4]) == 0 {
		c.CancelJobID(jobID)
		if len(resp) >= 12 && binary.LittleEndian.Uint32(resp[8:12]) == 1 {
			return "", errors.New("print job rejected: insufficient balance")
		}
		return "", errors.New("print job rejected by server")
	}

	now := uint32(time.Now().Unix())
	totalPages := uint32(opts.Pages * opts.Copies)

	job := make([]byte, PrintJobSize)
	putCString(job, 0x000, 20, jobID)
	putCString(job, 0x014, 256, hexPrinter)
	putCString(job, 0x114, 256, hexOSUser)
	putCString(job, 0x214, 256, hexUser)
	putCString(job, 0x314, 256, hexHost)
	putCString(job, 0x514, 384, hexDoc)

	binary.LittleEndian.PutUint32(job[0x694:0x698], now)
	putCString(job, 0x698, 48, opts.PaperSize)
	binary.LittleEndian.PutUint32(job[0x6c8:0x6cc], uint32(opts.Pages))
	binary.LittleEndian.PutUint32(job[0x6cc:0x6d0], uint32(opts.Copies))
	binary.LittleEndian.PutUint32(job[0x6d4:0x6d8], totalPages)

	binary.LittleEndian.PutUint32(job[0x764:0x768], uint32(opts.Color))
	binary.LittleEndian.PutUint32(job[0x768:0x76c], uint32(opts.Duplex))

	binary.LittleEndian.PutUint32(job[0x86c:0x870], now)
	binary.LittleEndian.PutUint32(job[0x880:0x884], 1) // hasLoginUser
	if opts.Color == ColorFull {
		binary.LittleEndian.PutUint32(job[0x890:0x894], totalPages)
	} else {
		binary.LittleEndian.PutUint32(job[0x88c:0x890], totalPages)
	}

	paperDim := fmt.Sprintf("%.02f %.02f %d", opts.WidthMM, opts.HeightMM, opts.Orientation)
	putCString(job, 0x894, 64, paperDim)

	// DPI & paper ID
	binary.LittleEndian.PutUint32(job[0x9e4:0x9e8], 0x01000000|uint32(opts.Resolution&0xffff))
	binary.LittleEndian.PutUint32(job[0x9ec:0x9f0], uint32(opts.PaperID))
	// Standard DEVMODE-like fields observed on live server
	binary.LittleEndian.PutUint32(job[0xd74:0xd78], 0x00010064)
	binary.LittleEndian.PutUint32(job[0xd78:0xd7c], uint32(opts.Resolution<<16)|0x000f)
	binary.LittleEndian.PutUint32(job[0xd7c:0xd80], uint32(opts.Resolution<<16)|0x0001)
	binary.LittleEndian.PutUint32(job[0xd80:0xd84], 0x00010003)
	binary.LittleEndian.PutUint32(job[0xd90:0xd94], 0x00010000)

	putCString(job, 0xdd8, 20, jobID)

	if err := sendPacket(conn, CmdData, job); err != nil {
		return "", fmt.Errorf("send PrintJobInfo: %w", err)
	}
	return jobID, nil
}

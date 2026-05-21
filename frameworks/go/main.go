package main

import (
	"encoding/json"
	"math/rand"
	"sort"
	"time"
	"net/http"
	"io"
)

type PingResponse struct {
	Status    string `json:"status"`
	Timestamp int64  `json:"timestamp"`
}

type IOSimResponse struct {
	DBRead     bool   `json:"db_read"`
	Rows       int    `json:"rows"`
	LatencyMs  int    `json:"latency_ms"`
}

type ComputeResponse struct {
	Sorted []float64 `json:"sorted"`
	Sum    float64   `json:"sum"`
	Min    float64   `json:"min"`
	Max    float64   `json:"max"`
	Count  int       `json:"count"`
}

func pingHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(PingResponse{Status: "ok", Timestamp: time.Now().UnixMilli()})
}

func serializeHandler(w http.ResponseWriter, r *http.Request) {
	body, err := io.ReadAll(r.Body)
	if err != nil {
		http.Error(w, `{"error":"read failed"}`, 400)
		return
	}
	defer r.Body.Close()

	var data map[string]interface{}
	if err := json.Unmarshal(body, &data); err != nil {
		http.Error(w, `{"error":"invalid json"}`, 400)
		return
	}
	data["benchmark_processed"] = true
	data["processed_at"] = float64(time.Now().UnixMilli())
	if items, ok := data["items"]; ok {
		if arr, ok := items.([]interface{}); ok {
			data["item_count"] = float64(len(arr))
		}
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(data)
}

func computeHandler(w http.ResponseWriter, r *http.Request) {
	data := make([]float64, 1000)
	for i := range data {
		data[i] = rand.Float64()
	}
	sort.Float64s(data)
	sum := 0.0
	for _, v := range data {
		sum += v
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(ComputeResponse{
		Sorted: data[:10],
		Sum:    sum,
		Min:    data[0],
		Max:    data[999],
		Count:  1000,
	})
}

func ioSimHandler(w http.ResponseWriter, r *http.Request) {
	time.Sleep(5 * time.Millisecond)
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(IOSimResponse{DBRead: true, Rows: 42, LatencyMs: 5})
}

func main() {
	http.HandleFunc("/ping", pingHandler)
	http.HandleFunc("/serialize", serializeHandler)
	http.HandleFunc("/compute", computeHandler)
	http.HandleFunc("/io-sim", ioSimHandler)
	http.ListenAndServe("0.0.0.0:8002", nil)
}

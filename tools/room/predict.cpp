// Optional Apple Accelerate implementation of build_pool.dereverberate.
// Input is contiguous complex64 STFT data, indexed by frequency then time.
// The output overwrites it. Each bin has its own 16-tap predictor.
#define ACCELERATE_NEW_LAPACK
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cmath>
#include <complex>
#include <vector>
using C = std::complex<float>;
extern "C" void predict(C *data, int bins, int n) {
    constexpr int m = 16;
    int stride = (n + 18 + 15) & ~15;
    std::vector<float> x(stride * 2), w(n), e(n + 2), a(n * 32), stacked(n * 38);
    for (int f = 0; f < bins; ++f) {
        C *y = data + f * n;
        float *xr = x.data() + 18, *xi = xr + stride;
        for (int i = 0; i < n; ++i) {
            xr[i] = y[i].real();
            xi[i] = y[i].imag();
        }
        // The first 16 rows are delayed frames. Row 18 is the target.
        // Store real and imaginary components separately for real SGEMM.
        for (int j = 0; j < 19; ++j) {
            std::copy_n(xr - 18 + j, n, stacked.data() + j * n);
            std::copy_n(xi - 18 + j, n, stacked.data() + (19 + j) * n);
        }
        for (int it = 0; it < 4; ++it) {
            for (int i = 0; i < n; ++i)
                e[i + 1] = std::norm(y[i]);
            float mx = 0;
            for (int i = 0; i < n; ++i) {
                w[i] = .2f * (e[i] + e[i + 2]) + .6f * e[i + 1];
                mx = std::max(mx, w[i]);
            }
            for (auto &v : w)
                v = 1.f / std::max(v, 1e-4f * mx + 1e-14f);
            for (int j = 0; j < m; ++j) {
                vDSP_vmul(xr - 18 + j, 1, w.data(), 1, a.data() + j * n, 1, n);
                vDSP_vmul(xi - 18 + j, 1, w.data(), 1, a.data() + (j + m) * n, 1, n);
            }
            float b[32][38];
            cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, 32, 38, n, 1, a.data(), n,
                        stacked.data(), n, 0, &b[0][0], 38);
            // Recombine the four real products as X^H W [X | y].
            C R[16][17];
            float trace = 0;
            for (int j = 0; j < m; ++j) {
                for (int k = 0; k <= m; ++k) {
                    int q = k == m ? 18 : k;
                    R[j][k] = C(b[j][q] + b[j + m][q + 19], b[j][q + 19] - b[j + m][q]);
                }
                trace += R[j][j].real();
            }
            // Diagonal loading makes the normal matrix positive definite.
            // Eliminate and back-substitute in the augmented matrix.
            for (int j = 0; j < m; ++j)
                R[j][j] += .004f * trace / m + 1e-7f;
            for (int j = 0; j < m; ++j) {
                float inv = 1.f / R[j][j].real();
                for (int k = j + 1; k <= m; ++k)
                    R[j][k] *= inv;
                for (int l = j + 1; l < m; ++l)
                    for (int k = j + 1; k <= m; ++k)
                        R[l][k] -= R[l][j] * R[j][k];
            }
            for (int j = m - 1; j >= 0; --j)
                for (int k = j + 1; k < m; ++k)
                    R[j][m] -= R[j][k] * R[k][m];
            for (int i = 0; i < n; ++i)
                y[i] = C(xr[i], xi[i]);
            for (int j = 0; j < m; ++j)
                for (int i = 0; i < n; ++i)
                    y[i] -= R[j][m] * C(xr[i - 18 + j], xi[i - 18 + j]);
        }
    }
}

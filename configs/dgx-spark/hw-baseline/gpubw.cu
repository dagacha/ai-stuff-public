#include <cstdio>
#include <cuda_runtime.h>
#define N (128UL*1024*1024) // 128M doubles = 1 GiB per array
__global__ void copy(double*c,const double*a,size_t n){size_t i=blockIdx.x*(size_t)blockDim.x+threadIdx.x;if(i<n)c[i]=a[i];}
__global__ void triad(double*a,const double*b,const double*c,size_t n){size_t i=blockIdx.x*(size_t)blockDim.x+threadIdx.x;if(i<n)a[i]=b[i]+3.0*c[i];}
__global__ void init(double*a,double*b,double*c,size_t n){size_t i=blockIdx.x*(size_t)blockDim.x+threadIdx.x;if(i<n){a[i]=1;b[i]=2;c[i]=0;}}
int main(){
  size_t f,t; cudaMemGetInfo(&f,&t); printf("gpu mem free %.1f / %.1f GiB\n",f/1073741824.0,t/1073741824.0);
  double *a,*b,*c; cudaMalloc(&a,N*8);cudaMalloc(&b,N*8);cudaMalloc(&c,N*8);
  int bs=256; size_t g=(N+bs-1)/bs; init<<<g,bs>>>(a,b,c,N); cudaDeviceSynchronize();
  cudaEvent_t s,e; cudaEventCreate(&s);cudaEventCreate(&e); float ms; double best;
  best=1e9; for(int r=0;r<10;r++){cudaEventRecord(s);cudaMemcpyAsync(c,a,N*8,cudaMemcpyDeviceToDevice);cudaEventRecord(e);cudaEventSynchronize(e);cudaEventElapsedTime(&ms,s,e);if(ms<best)best=ms;}
  printf("memcpy D2D %7.1f GB/s\n",2.0*N*8/best/1e6);
  best=1e9; for(int r=0;r<10;r++){cudaEventRecord(s);copy<<<g,bs>>>(c,a,N);cudaEventRecord(e);cudaEventSynchronize(e);cudaEventElapsedTime(&ms,s,e);if(ms<best)best=ms;}
  printf("Copy       %7.1f GB/s\n",2.0*N*8/best/1e6);
  best=1e9; for(int r=0;r<10;r++){cudaEventRecord(s);triad<<<g,bs>>>(a,b,c,N);cudaEventRecord(e);cudaEventSynchronize(e);cudaEventElapsedTime(&ms,s,e);if(ms<best)best=ms;}
  printf("Triad      %7.1f GB/s\n",3.0*N*8/best/1e6);
  cudaError_t err=cudaGetLastError(); if(err) printf("cuda error: %s\n",cudaGetErrorString(err));
}

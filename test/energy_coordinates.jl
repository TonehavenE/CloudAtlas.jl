function perturbation(B, seed, radius)
    v = randn(MersenneTwister(seed), size(B, 1))
    return v .* (radius / physical_norm(B, v))
end

@testset "energy coordinates" begin
    @test_throws ArgumentError EnergyCoordinates([1.0 1.0;0.0 1.0])
    @test_throws PosDefException EnergyCoordinates([1.0 0.0;0.0 -1.0])
    @test_throws PosDefException EnergyCoordinates([1.0 1.0;1.0 1.0])
    for normalize in (false,true)
        model = ODEModel(1.0,2.0,1,1,3,[sx*sy*sz,sz*tx*tz];normalize)
        ec = EnergyCoordinates(model)
        x,v = perturbation(model.B,501,0.2),perturbation(model.B,502,1.0)
        q,w = to_energy(ec,x),to_energy(ec,v)
        @test ec.C' * ec.C ≈ model.B
        @test from_energy(ec,q) ≈ x
        @test dot(q,q) ≈ dot(x,model.B*x)
        ws = EnergyWorkspace(model)
        out = similar(q)
        @test_throws DimensionMismatch energy_rhs!(out,model,q[1:end-1],200.0,ec,ws)
        @test_throws DimensionMismatch energy_jvp!(out,model,q,w[1:end-1],200.0,ec,ws)
        expected_f = ec.C*model.f(x,200.0)
        expected_j = ec.C*(model.Df(x,200.0)*v)
        @test energy_rhs!(out,model,q,200.0,ec,ws) ≈ expected_f
        @test energy_jvp!(out,model,q,w,200.0,ec,ws) ≈ expected_j
        alias_q = copy(q)
        @test energy_rhs!(alias_q,model,alias_q,200.0,ec,ws) ≈ expected_f
        alias_w = copy(w)
        @test energy_jvp!(alias_w,model,q,alias_w,200.0,ec,ws) ≈ expected_j
        @test q == to_energy(ec,x)
        @test w == to_energy(ec,v)
    end
end
